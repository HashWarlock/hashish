module durable

import hashish.internal.model { ModelFailure, digest, encode, field, sha, str_field }
import json2
import os
import rand
import time

const overflow_bench_user = sha('overflow benchmark')
const overflow_bench_actor = 'editor@' + overflow_bench_user
const overflow_bench_prompt = 'Which dispatches need attention?'

fn overflow_bench_hooks() AutoSummary {
	return AutoSummary{
		allowed:        true
		pin:            sha('reviewed overflow policy')
		context_window: 256
		policy:         CompactionPolicy{true, 20, 30, 10}
		guard:          fn () ! {}
		packet:         fn (room map[string]json2.Any, _ []json2.Any) !string {
			return digest(room)
		}
		invoke:         fn (input map[string]json2.Any) !json2.Any {
			transcript := str_field(field(input, 'context').as_map(), 'transcript')
			assert transcript.contains('Dispatch record')
			assert !transcript.contains('Retained detail') && !transcript.contains(overflow_bench_prompt)
			return {
				'text':         json2.Any('Review the dispatch window.')
				'model':        json2.Any('local')
				'inputTokens':  120
				'outputTokens': 9
			}
		}
	}
}

// Prepare a fresh failure and review outside the timed interval. The
// original four messages and question fit the host's estimate. Only the
// synthetic provider's rejection creates this recovery opportunity.
fn overflow_bench_request(root string, hooks AutoSummary) !map[string]json2.Any {
	id := rand.uuid_v4()
	apply(root, 'shop', overflow_bench_actor, {
		'id':        json2.Any(id)
		'action':    'create'
		'title':     'Dispatch review'
		'requestId': rand.uuid_v4()
		'revision':  0
	})!
	for i in 1 .. 5 {
		apply(root, 'shop', overflow_bench_actor, {
			'id':        json2.Any(id)
			'action':    'message'
			'message':   if i == 4 { 'Retained detail'.repeat(8) } else { 'Dispatch record'.repeat(7) }
			'requestId': rand.uuid_v4()
			'revision':  i
		})!
	}
	pressure := context_pressure(root, 'shop', id, 5, overflow_bench_prompt, hooks.context_window,
		hooks.policy)!
	assert pressure.status == 'ready' && pressure.through == 3
	task := rand.uuid_v4()
	original := read_context_at(root, 'shop', id, 5, 32768)!
	generate(root, 'shop', overflow_bench_actor, {
		'id':            json2.Any(id)
		'action':        'generate'
		'requestId':     task
		'revision':      5
		'provider':      'local_reply'
		'prompt':        overflow_bench_prompt
		'policyDigest':  hooks.pin
		'contextDigest': digest(original)
	})!
	current := claim(root, 'shop', overflow_bench_actor, id, task)!.as_map()
	assert field(current, 'attempt').int() == 1
	failure := ModelFailure{
		http_status:      400
		provider_limit:   true
		context_overflow: true
	}
	model_failed(root, 'shop', overflow_bench_actor, id, task, str_field(current, 'lease'), failure,
		GenerationHooks{
		overflow_review: fn (_ map[string]json2.Any) bool {
			return true
		}
	})!
	plan := overflow_plan(root, 'shop', overflow_bench_actor, id, 8, task, hooks)!.as_map()
	assert field(plan, 'through').int() == 3 && field(plan, 'total').int() == 5
	return {
		'id':          json2.Any(id)
		'revision':    8
		'requestId':   rand.uuid_v4()
		'provider':    'local_reply'
		'prompt':      overflow_bench_prompt
		'autoCompact': json2.Any({
			'hash':           field(plan, 'hash')
			'share':          true
			'overflowTaskId': task
		})
	}
}

fn overflow_bench_verify(root string, input map[string]json2.Any, ack json2.Any) ! {
	id := str_field(input, 'id')
	task := str_field(field(input, 'autoCompact').as_map(), 'overflowTaskId')
	assert str_field(ack.as_map(), 'taskId') == task && field(ack.as_map(), 'revision').int() == 10
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'revision').int() == 10 && field(room, 'messageCount').int() == 5
	entries := field(room, 'entries').as_array()
	assert entries.filter(str_field(it.as_map(), 'message') == overflow_bench_prompt).len == 1
	assert str_field(entries[8].as_map(), 'action') == 'compact'
	assert str_field(entries[9].as_map(), 'action') == 'resume'
	tasks := field(room, 'tasks').as_array()
	assert tasks.len == 1 && str_field(tasks[0].as_map(), 'status') == 'pending'
	// Claiming the resumed turn must retain the original attempt number.
	resumed := claim(root, 'shop', overflow_bench_actor, id, task)!.as_map()
	assert field(resumed, 'attempt').int() == 1 && str_field(resumed, 'status') == 'running'
}

fn overflow_bench_series(ns []i64) json2.Any {
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'ns':    json2.Any(ns.map(json2.Any(it)))
		'p50Ns': json2.Any(sorted[49])
		'p95Ns': json2.Any(sorted[94])
		'p99Ns': json2.Any(sorted[98])
	}
}

fn test_overflow_recovery_benchmark() ! {
	if os.getenv('HASHISH_OVERFLOW_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'overflow-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	hooks := overflow_bench_hooks()
	repeat := AutoSummary{
		...hooks
		invoke: fn (_ map[string]json2.Any) !json2.Any {
			return error('Receipt replay attempted another summary')
		}
	}
	mut resume := []i64{cap: 100}
	mut replay := []i64{cap: 100}
	for i in 0 .. 110 {
		input := overflow_bench_request(root, hooks)!
		first := time.new_stopwatch()
		ack := auto_compact(root, 'shop', overflow_bench_actor, input, hooks)!
		resumed := first.elapsed().nanoseconds()
		second := time.new_stopwatch()
		same := auto_compact(root, 'shop', overflow_bench_actor, input, repeat)!
		replayed := second.elapsed().nanoseconds()
		assert same == ack
		overflow_bench_verify(root, input, ack)!
		if i >= 10 {
			resume << resumed
			replay << replayed
		}
	}
	charges := usage(root, 'shop', overflow_bench_user)!.as_map()
	assert field(charges, 'responses').int() == 110
	assert field(charges, 'inputTokens').int() == 110 * 120
	assert field(charges, 'outputTokens').int() == 110 * 9
	println(encode(json2.Any({
		'messages':  json2.Any(4)
		'covered':   3
		'questions': 1
		'warmup':    10
		'samples':   resume.len
		'resume':    overflow_bench_series(resume)
		'replay':    overflow_bench_series(replay)
	})))
}
