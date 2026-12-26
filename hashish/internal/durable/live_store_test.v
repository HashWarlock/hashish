module durable

import hashish.internal.model { encode, field, parse_json, str_field }
import hashish.internal.storage
import json2
import os
import rand
import time

fn journal_test_root() !string {
	root := os.join_path(os.temp_dir(), 'vroom-live-' + rand.uuid_v4())
	os.mkdir_all(root)!
	return root
}

fn journal_files(example map[string]json2.Any, key string) map[string]string {
	mut out := map[string]string{}
	for name, text in field(example, key).as_map() { out[name] = text.str() }
	return out
}

fn journal_cases() ![]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-jsonl-commit.json').to_string()
	blob := parse_json(raw)!.as_map()
	assert str_field(blob, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return field(blob, 'cases').as_array()
}

fn journal_case(name string) !map[string]json2.Any {
	for item in journal_cases()! {
		if str_field(item.as_map(), 'name') == name { return item.as_map() }
	}
	return error('Missing case')
}

struct JournalAudit {
mut:
	events   []string
	receipts []i64
}

fn test_live_commit_matches_pi_before_and_after_cleanup() ! {
	root := journal_test_root()!
	defer { os.rmdir_all(root) or {} }
	cases := journal_cases()!
	assert cases.len == 34
	mut total := 0
	mut refused := 0
	mut partial := 0
	mut compacted := 0
	for item in cases {
		sample := item.as_map()
		name := str_field(sample, 'name')
		original := journal_files(sample, 'files')
		published := journal_files(sample, 'published')
		final := journal_files(sample, 'reclaimed')
		storage.publish_jsonl_store(root, name, original)!
		store := open_live_store(root, name, 'write')!
		mut log := &JournalAudit{}
		mut o := store.owner
		o.observe = fn [mut log] (op string, file string) ! {
			log.events << op + ':' + file
		}
		receive := fn [root, name, store, published, mut log] (index int, seq i64) {
			copy := storage.read_jsonl_store(root, name) or { panic(err) }
			assert copy == published, name
			status := store.status() or { panic(err) }
			assert field(status.as_map(), 'lastSequence').i64() >= seq
			assert log.receipts.len == index
			log.events << 'receipt:' + seq.str()
			log.receipts << seq
		}
		result := store.commit(encode(field(sample, 'request')), receive)!
		assert result.refused == field(sample, 'refused').bool(), name
		expect := field(sample, 'receipts').as_array().map(it.as_array()[1].i64())
		assert result.receipts == expect && log.receipts == expect, name
		if name == 'interleaved-ordinals' {
			assert log.events == ['append:task-2.jsonl', 'append:doc-3.jsonl', 'append:task-4.jsonl',
				'flush:task-2.jsonl', 'flush:doc-3.jsonl', 'flush:task-4.jsonl', 'directory:',
				'append:main.jsonl', 'flush:main.jsonl', 'receipt:2', 'receipt:3']
		}
		total += result.receipts.len
		if result.refused {
			refused++
			if result.receipts.len > 0 { partial++ }
		}
		if published != final { compacted++ }
		store.close()
		after := storage.read_jsonl_store(root, name)!
		assert after == final, name
		reader := open_live_store(root, name, 'read')!
		status := reader.status()!
		assert field(status.as_map(), 'lastSequence').i64() == result.sequence(), name
		reader.close()
	}
	assert total == 39 && refused == 17 && partial == 2 && compacted == 7
}

fn test_live_open_preserves_readers_repairs_writers_and_refuses_corruption() ! {
	root := journal_test_root()!
	defer { os.rmdir_all(root) or {} }
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-jsonl-recovery.json').to_string()
	blob := parse_json(raw)!.as_map()
	assert str_field(blob, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	mut ok := 0
	mut rejected := 0
	for i, item in field(blob, 'cases').as_array() {
		sample := item.as_map()
		name := 'trial-${i}'
		mut contents := journal_files(sample, 'files')
		if 'cutBytes' in sample {
			for file, length in field(sample, 'cutBytes').as_map() {
				contents[file] = contents[file][..length.int()]
			}
		}
		path := os.join_path(root, name)
		os.mkdir(path, mode: 0o700)!
		for file, bytes in contents {
			target := os.join_path(path, file)
			os.write_file(target, bytes)!
			$if !windows {
				os.chmod(target, 0o600)!
			}
		}
		if !field(sample, 'ok').bool() {
			for mode in ['read', 'write'] {
				if bad := open_live_store(root, name, mode) {
					bad.close()
					assert false, name
				}
			}
			original := storage.read_jsonl_store(root, name)!
			assert original == contents
			rejected++
			continue
		}
		reader := open_live_store(root, name, 'read')!
		before := storage.read_jsonl_store(root, name)!
		assert before == contents, name
		writer := open_live_store(root, name, 'write')!
		after := storage.read_jsonl_store(root, name)!
		assert after == journal_files(sample, 'repaired'), name
		head := reader.refresh()!
		status := writer.status()!
		assert field(status.as_map(), 'lastSequence').i64() == head
		writer.close()
		reader.close()
		ok++
	}
	assert ok == 23 && rejected == 23
}

fn test_live_publication_failure_stops_writes_and_withholds_receipts() ! {
	root := journal_test_root()!
	defer { os.rmdir_all(root) or {} }
	sample := journal_case('interleaved-ordinals')!
	original := journal_files(sample, 'files')
	for i, fault in ['append:task-2.jsonl', 'append:doc-3.jsonl', 'append:task-4.jsonl',
		'flush:task-2.jsonl', 'flush:doc-3.jsonl', 'flush:task-4.jsonl', 'directory:',
		'append:main.jsonl', 'flush:main.jsonl'] {
		name := 'failure-${i}'
		storage.publish_jsonl_store(root, name, original)!
		prior := open_live_store(root, name, 'read')!
		store := open_live_store(root, name, 'write')!
		mut o := store.owner
		o.observe = fn [fault] (stage string, file string) ! {
			if stage + ':' + file == fault { return error('injected') }
		}
		mut log := &JournalAudit{}
		receive := fn [mut log] (_ int, seq i64) { log.receipts << seq }
		if _ := store.commit(encode(field(sample, 'request')), receive) {
			assert false, fault
		}
		assert store.is_closed() && log.receipts.len == 0, fault
		if _ := store.status() {
			assert false
		}
		if _ := store.mint_id() {
			assert false
		}
		if _ := store.exchange('{"op":"conversation","id":1}') {
			assert false
		}
		store.close()
		// A failed final flush may already have written the entire marker.
		// The surviving bytes alone determine what reopening can confirm.
		reader := open_live_store(root, name, 'read')!
		status := reader.status()!
		head := if fault == 'flush:main.jsonl' { 3 } else { 1 }
		observed := prior.refresh()!
		assert observed == head, fault
		prior.close()
		assert field(status.as_map(), 'lastSequence').int() == head, fault
		entry := reader.exchange('{"op":"entry","id":5}')!
		assert (entry is json2.Null) == (head == 1)
		reader.close()
		writer := open_live_store(root, name, 'write')!
		actual := writer.status()!
		assert field(actual.as_map(), 'lastSequence').int() == head
		writer.close()
	}
}

fn test_live_reclaim_failures_never_roll_back_a_receipt() ! {
	root := journal_test_root()!
	defer { os.rmdir_all(root) or {} }
	for i, fault in ['stage', 'flush', 'rename', 'remove'] {
		sample := journal_case(if fault == 'remove' {
			'live-to-terminal'
		} else {
			'latest-replace-and-append'
		})!
		name := 'cleanup-${i}'
		storage.publish_jsonl_store(root, name, journal_files(sample, 'files'))!
		store := open_live_store(root, name, 'write')!
		mut o := store.owner
		o.observe = fn [fault] (stage string, file string) ! {
			if stage == fault && (stage != 'flush' || file.ends_with('.reclaim')) {
				return error('injected')
			}
		}
		answer := store.commit(encode(field(sample, 'request')), ignore_memory_receipt)!
		assert !answer.refused && answer.receipts.len == field(sample, 'stored').int()
		status := store.status()!
		assert field(status.as_map(), 'maintenancePending').bool(), fault
		store.close()
		again := open_live_store(root, name, 'write')!
		after := storage.read_jsonl_store(root, name)!
		assert after == journal_files(sample, 'reclaimed'), fault
		again.close()
	}
}

fn journal_count(store LiveStore, at string) !int {
	view := store.exchange('{"op":"document","id":3,"at":${at}}')!
	return field(field(view.as_map(), 'value').as_map(), 'count').int()
}

fn publish_while_reading(writer LiveStore, request string) !LiveCommit {
	return writer.commit(request, ignore_memory_receipt)!
}

fn test_live_refresh_retries_during_publication_and_never_sees_half_a_batch() ! {
	root := journal_test_root()!
	defer { os.rmdir_all(root) or {} }
	sample := journal_case('interleaved-ordinals')!
	storage.publish_jsonl_store(root, 'overlap', journal_files(sample, 'files'))!
	writer := open_live_store(root, 'overlap', 'write')!
	defer { writer.close() }
	reader := open_live_store(root, 'overlap', 'read')!
	defer { reader.close() }
	ready := chan bool{cap: 1}
	resume := chan bool{cap: 5}
	mut w := writer.owner
	mut r := reader.owner
	w.observe = fn [ready, resume] (stage string, file string) ! {
		if stage == 'append' && file == 'main.jsonl' {
			ready <- true
			select {
				_ := <-resume {
				}
				5 * time.second {
					return error('Reader never observed contention')
				}
			}
		}
	}
	r.observe = fn [resume] (stage string, _ string) ! {
		if stage == 'retry' { resume <- true }
	}
	job := spawn publish_while_reading(writer, encode(field(sample, 'request')))
	select {
		_ := <-ready {
		}
		5 * time.second {
			return error('Writer never reached the main append')
		}
	}
	first := reader.exchange('{"op":"document","id":3,"at":"current"}')!
	assert first is json2.Null
	head := reader.refresh()!
	answer := job.wait()!
	assert head == 3 && answer.receipts == [i64(2), 3]
	current := journal_count(reader, '"current"')!
	at_two := journal_count(reader, '2')!
	assert current == 1 && at_two == 0
}

fn test_live_nested_receipt_cannot_reclaim_a_successor() ! {
	root := journal_test_root()!
	defer { os.rmdir_all(root) or {} }
	sample := journal_case('latest-replace-and-append')!
	storage.publish_jsonl_store(root, 'nested', journal_files(sample, 'files'))!
	store := open_live_store(root, 'nested', 'write')!
	defer { store.close() }
	reserved := store.mint_id()!
	receive := fn [store] (index int, seq i64) {
		if index == 0 {
			assert seq == 3
			newer := store.commit('{"expectedSequence":5,"batches":[[
				{"type":"document.change","id":3,"content":{"kind":"base","version":3,"value":{"count":5}}}
			]]}', ignore_memory_receipt) or { panic(err) }
			assert newer.receipts == [i64(6)]
		}
	}
	result := store.commit(encode(field(sample, 'request')), receive)!
	assert result.receipts == [i64(3), 4, 5]
	next := store.mint_id()!
	assert next == reserved + 1
	store.close()
	after := storage.read_jsonl_store(root, 'nested')!
	assert after['doc-3.jsonl'].count('\n') == 1
	reader := open_live_store(root, 'nested', 'read')!
	defer { reader.close() }
	current := journal_count(reader, '"current"')!
	assert current == 5
}

fn test_live_journal_publication_query_and_reopen() ! {
	root := journal_test_root()!
	defer { os.rmdir_all(root) or {} }
	sample := journal_case('interleaved-ordinals')!
	original := journal_files(sample, 'files')
	request := encode(field(sample, 'request'))
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	for round in 0 .. (if measuring { 110 } else { 1 }) {
		name := 'bench-${round}'
		storage.publish_jsonl_store(root, name, original)!
		writer := open_live_store(root, name, 'write')!
		timer := time.new_stopwatch()
		result := writer.commit(request, ignore_memory_receipt)!
		current := journal_count(writer, '"current"')!
		historical := journal_count(writer, '2')!
		writer.close()
		reader := open_live_store(root, name, 'read')!
		again := journal_count(reader, '"current"')!
		reader.close()
		elapsed := timer.elapsed().nanoseconds()
		assert result.receipts == [i64(2), 3] && !result.refused
		assert current == 1 && historical == 0 && again == current
		if round >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'batches':  json2.Any(2)
		'sidecars': 3
		'reads':    3
		'warmup':   10
		'samples':  samples.len
		'p50Ns':    sorted[49]
		'p95Ns':    sorted[94]
		'p99Ns':    sorted[98]
		'ns':       json2.Any(samples.map(json2.Any(it)))
	}))
}

fn test_live_retirement_and_latest_replacement_preserve_rewindable_history() ! {
	root := journal_test_root()!
	defer { os.rmdir_all(root) or {} }
	sample := journal_case('interleaved-ordinals')!
	storage.publish_jsonl_store(root, 'review', journal_files(sample, 'reclaimed'))!
	writer := open_live_store(root, 'review', 'write')!
	defer { writer.close() }
	result := writer.commit('{"expectedSequence":3,"batches":[[
		{"type":"document.create","record":{"id":6,"kind":"result","scope":{"kind":"conversation","conversationId":1},
		"history":"latest","fork":"current"},"content":{"kind":"base","version":1,"value":{"count":4}}}
	],[
		{"type":"task","value":{"id":2,"conversationId":1,"kind":"review","version":1,"input":null,
		"background":false,"abortRequested":true,"state":{"status":"terminal","outcome":{"status":"completed","result":"accepted"}}}},
		{"type":"document.change","id":6,"content":{"kind":"base","version":2,"value":{"count":5}}}
	]]}', ignore_memory_receipt)!
	assert result.receipts == [i64(4), 5] && !result.refused
	writer.close()
	after := storage.read_jsonl_store(root, 'review')!
	assert 'task-2.jsonl' !in after && 'task-4.jsonl' in after
	assert after['doc-6.jsonl'].count('\n') == 1
	assert after['doc-3.jsonl'] == journal_files(sample, 'reclaimed')['doc-3.jsonl']
	reader := open_live_store(root, 'review', 'read')!
	defer { reader.close() }
	current := journal_count(reader, '"current"')!
	prior := journal_count(reader, '2')!
	assert current == 1 && prior == 0
	latest := reader.exchange('{"op":"document","id":6,"at":"current"}')!
	assert field(field(latest.as_map(), 'value').as_map(), 'count').int() == 5
}
