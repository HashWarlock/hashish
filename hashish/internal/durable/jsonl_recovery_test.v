module durable

import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, sha, str_field }
import json2
import os
import time

fn recovery_samples() ![]json2.Any {
	src := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-jsonl-recovery.json').to_string()
	data := json2.decode[map[string]json2.Any](src, strict: true)!
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return field(data, 'cases').as_array()
}

fn recovery_files(sample map[string]json2.Any, key string) map[string]string {
	mut out := map[string]string{}
	for name, text in field(sample, key).as_map() {
		out[name] = text.str()
	}
	if key == 'files' && 'cutBytes' in sample {
		for name, length in field(sample, 'cutBytes').as_map() {
			out[name] = out[name][..length.int()]
		}
	}
	return out
}

fn test_jsonl_storage_reads_the_same_commits_and_repairs_as_pi() ! {
	mut ok := 0
	mut rejected := 0
	for raw in recovery_samples()! {
		sample := raw.as_map()
		name := str_field(sample, 'name')
		files := recovery_files(sample, 'files')
		plan := recover_jsonl(files) or {
			assert !field(sample, 'ok').bool(), name + ': ' + err.msg()
			rejected++
			continue
		}
		assert field(sample, 'ok').bool(), name
		assert plan.files == recovery_files(sample, 'repaired'), name
		assert digest(plan.state.snapshot()) == digest(field(sample, 'snapshot')), name
		stats := plan.report.as_map()
		assert digest(field(stats, 'counts')) == digest(field(sample, 'counts')), name
		assert field(stats, 'needsRecovery').bool() == (files != plan.files), name
		assert files == recovery_files(sample, 'files'), name
		again := recover_jsonl(plan.files)!
		assert again.files == plan.files, name
		assert !field(again.report.as_map(), 'needsRecovery').bool(), name
		assert digest(again.state.snapshot()) == digest(plan.state.snapshot()), name
		ok++
	}
	assert ok == 23 && rejected == 23
}

fn test_jsonl_storage_rejects_unrecognized_paths_and_excess_input() ! {
	if _ := recover_jsonl(map[string]string{}) {
		assert false
	}
	for name in ['doc-01.jsonl', 'doc-.jsonl', '../main.jsonl', 'doc-1.jsonl/child',
		'doc-1.jsonl.reclaim.reclaim', 'main.jsonl.reclaim', 'task--2.jsonl', 'other.jsonl'] {
		if _ := recover_jsonl({
			'main.jsonl': ''
			name:         ''
		}) {
			assert false, name
		}
	}
	mut files := {
		'main.jsonl': ''
	}
	for i in 0 .. 255 { files['doc-' + i.str() + '.jsonl'] = '' }
	assert recover_jsonl(files)!.files.len == 256
	files['doc-255.jsonl'] = ''
	if _ := recover_jsonl(files) {
		assert false
	}
	exact := 'x'.repeat(16 * 1024 * 1024)
	plan := recover_jsonl({
		'main.jsonl': exact
	})!
	assert plan.files['main.jsonl'] == '' && field(plan.report.as_map(), 'tornBytes').int() == exact.len
	if _ := recover_jsonl({
		'main.jsonl':   exact
		'task-3.jsonl': 'x'
	}) {
		assert false
	}
}

fn test_sidecar_recovery_accepts_only_prefix_then_retained_range_then_tail() {
	// Enumerate all 4-record sequences of reclaimed, retained and
	// unconfirmed records. No later cut may hide a retained byte.
	for code in 0 .. 81 {
		mut first := -1
		mut end := 40
		mut tail := false
		mut previous := -1
		mut value := code
		mut kept := []int{}
		for i in 0 .. 4 {
			kind := value % 3
			value /= 3
			action, lower, upper := contracts.jsonl_record_action(kind != 2, tail, kind == 0,
				first, end, i * 10)
			if kind < previous {
				assert action == 0
				assert lower == first && upper == end
				break
			}
			assert action == [2, 3, 1][kind]
			if kind == 1 { kept << i }
			assert lower == if kept.len == 0 { -1 } else { kept.first() * 10 }
			if kind == 2 && !tail { assert upper == i * 10 } else { assert upper == end }
			first = lower
			end = upper
			tail = kind == 2
			previous = kind
		}
	}
}

fn test_jsonl_storage_counts_without_leaking_record_data() ! {
	main := '{"format":1,"type":"commit","seq":9007199254740991,"writes":[{"type":"task.sidecar","id":1,"ordinal":9007199254740991}]}'
	task := '{"format":1,"type":"record","seq":9007199254740991,"ordinal":9007199254740991,"payload":{"type":"task","value":{"id":1,"kind":"opaque","state":{"status":"running"}}}}'
	files := {
		'main.jsonl':   main + '\n' + '{\"seq\":'
		'task-1.jsonl': task + '\n'
	}
	plan := recover_jsonl(files)!
	assert plan.files['task-1.jsonl'] == task + '\n'
	assert plan.files['main.jsonl'] == main + '\n'
	assert !encode(plan.report).contains('opaque')
	assert field(plan.report.as_map(), 'lastSequence').i64() == 9007199254740991
}

// Supersede two earlier versions. A newer, unconfirmed base must not
// discard the last committed version or its edits. The marker is torn.
fn recovery_workload() map[string]string {
	mut main := []string{}
	mut side := []string{}
	for n in 1 .. 258 {
		seq := n.str()
		op := if n == 1 {
			'{"type":"conversation","value":{"id":1}},{"type":"document.create","record":{"id":3,"kind":"plan","scope":{"kind":"conversation","conversationId":1},"history":"latest","fork":"current"},"ordinal":0}'
		} else {
			'{"type":"document.change","id":3,"ordinal":0}'
		}
		if n < 257 {
			main << '{"format":1,"type":"commit","seq":' + seq + ',"writes":[' + op + ']}\n'
		}
		payload := if n in [1, 65, 129, 257] {
			'{"kind":"base","version":1,"value":{"count":' + seq + '}}'
		} else {
			'{"kind":"delta","version":1,"ops":[["s",["count"],' + seq + ']]}'
		}
		side << '{"format":1,"type":"record","seq":' + seq + ',"ordinal":0,"payload":{"type":"document","id":3,"content":' + payload + '}}\n'
	}
	return {
		'main.jsonl':  main.join('') + '{"format":1,'
		'doc-3.jsonl': side.join('')
	}
}

fn test_jsonl_latest_base_requires_a_marker_and_replay_is_stable() ! {
	files := recovery_workload()
	plan := recover_jsonl(files)!
	report := plan.report.as_map()
	// Hash the same byte streams (main, then document) as the pinned writer.
	input := sha(files['main.jsonl'] + files['doc-3.jsonl'])
	output := sha(plan.files['main.jsonl'] + plan.files['doc-3.jsonl'])
	assert input == 'sha256:154c89f1e5978d900dd47a1d25e37bb3c5c55e604c5fc28a701bb43016f18e7e'
	assert output == 'sha256:a57de5be8220bdde85cb01e9f61e1a071a17e1f97608af5059c70918e692fb98'
	assert field(report, 'commits').int() == 256
	assert field(report, 'tornBytes').int() == 12
	assert field(report, 'unconfirmedRecords').int() == 1
	assert field(report, 'reclaimedRecords').int() == 128
	assert plan.files['doc-3.jsonl'].starts_with('{"format":1,"type":"record","seq":129,')
	assert plan.files['doc-3.jsonl'].count('\n') == 128
	doc := field(plan.state.snapshot().as_map(), 'documents').as_array()[0].as_map()
	assert field(field(doc, 'value').as_map(), 'count').int() == 256
	assert field(doc, 'deltasSinceBase').int() == 127
	rebuilt := recover_jsonl(plan.files)!
	assert digest(plan.state.snapshot()) == digest(rebuilt.state.snapshot())
	assert plan.files == rebuilt.files
	if os.getenv('HASHISH_JSONL_RECOVERY_BENCH') != '1' { return }
	mut samples := []i64{cap: 100}
	for round in 0 .. 110 {
		timer := time.new_stopwatch()
		recovery := recover_jsonl(files)!
		elapsed := timer.elapsed().nanoseconds()
		assert recovery.files == rebuilt.files
		assert digest(recovery.state.snapshot()) == digest(plan.state.snapshot())
		if round >= 10 { samples << elapsed }
	}
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'commits': json2.Any(256)
		'records': 257
		'bytes':   field(report, 'inputBytes')
		'input':   input
		'output':  output
		'samples': samples.len
		'warmup':  10
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(samples.map(json2.Any(it)))
	}))
}
