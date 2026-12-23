module durable

import hashish.internal.model { encode, field, sha, str_field, strings_any }
import json2
import os
import rand
import time

fn follow_bench_request(room string, revision int, action string) map[string]json2.Any {
	return {
		'id':        json2.Any(room)
		'requestId': rand.uuid_v4()
		'revision':  revision
		'action':    action
	}
}

// The fixture is synthetic, private and closed before copying. Each timed
// call starts from the same committed state without a prior idempotency key.
fn follow_bench_copy(source string, dest string) ! {
	os.mkdir_all(os.join_path(dest, '.hashstack'), mode: 0o700)!
	os.cp_all(source, dest, false)!
}

fn follow_bench_stats(ns []i64) json2.Any {
	assert ns.len == 100 && ns.all(it > 0)
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'samples': json2.Any(ns.len)
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
		'ns':      json2.Any(ns.map(json2.Any(it)))
	}
}

fn test_follow_up_storage_benchmark() ! {
	if os.getenv('HASHISH_FOLLOW_UP_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'follow-bench-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	full := os.join_path(root, 'full')
	ready := os.join_path(root, 'ready')
	room := rand.uuid_v4()
	actor := 'mapper@' + sha('follow-up benchmark')
	mut create := follow_bench_request(room, 0, 'create')
	create['title'] = 'Synthetic queue'
	apply(full, 'demo', actor, create)!
	mut ids := []string{}
	for n in 1 .. 33 {
		mut request := follow_bench_request(room, n, 'generate')
		request['prompt'] = 'Question ' + n.str()
		request['provider'] = 'local_reply'
		request['contextDigest'] = sha('initial')
		request['policyDigest'] = sha('approved')
		if ids.len > 0 { request['afterTaskId'] = ids.last() }
		receipt := generate(full, 'demo', actor, request)!
		ids << str_field(receipt.as_map(), 'taskId')
	}
	queued := read(full, 'demo', room)!.as_map()
	assert field(queued, 'activeTasks').int() == 32 && field(queued, 'messageCount').int() == 1
	assert field(queued, 'tasks').as_array().filter('waitingFor' in it.as_map()).len == 31
	mut cancel := follow_bench_request(room, 33, 'abort')
	cancel['taskId'] = ids[0]

	// The answer at revision 35 is historical when placement starts.
	follow_bench_copy(full, ready)!
	job := claim(ready, 'demo', actor, room, ids[0])!.as_map()
	respond(ready, 'demo', actor, room, ids[0], str_field(job, 'lease'), {
		'model':        json2.Any('local.model')
		'text':         'First answer'
		'inputTokens':  2
		'outputTokens': 2
	})!
	mut later := follow_bench_request(room, 35, 'message')
	later['message'] = 'Subsequent note'
	apply(ready, 'demo', actor, later)!
	expected := task_info(ready, 'demo', room, ids[1])!.as_map()
	assert field(expected, 'readyRevision').int() == 35
	context_digest := sha('context at the first answer')

	mut placement := []i64{}
	mut withdrawal := []i64{}
	for i in 0 .. 110 {
		sample := os.join_path(root, 'sample')
		follow_bench_copy(ready, sample)!
		mut timer := time.new_stopwatch()
		place_follow_up(sample, 'demo', actor, room, expected, context_digest)!
		placed_ns := timer.elapsed().nanoseconds()
		placed := read(sample, 'demo', room)!.as_map()
		assert field(placed, 'revision').int() == 37 && field(placed, 'messageCount').int() == 4
		assert field(placed, 'activeTasks').int() == 31
		entries := field(placed, 'entries').as_array()
		assert str_field(entries[34].as_map(), 'action') == 'respond'
		assert str_field(entries[35].as_map(), 'message') == 'Subsequent note'
		assert str_field(entries[36].as_map(), 'message') == 'Question 2'
		assert str_field(entries[36].as_map(), 'afterTaskId') == ids[0]
		tasks := field(placed, 'tasks').as_array()
		assert tasks.len == 32 && tasks.filter('waitingFor' in it.as_map()).len == 30
		child := tasks[1].as_map()
		assert str_field(child, 'id') == ids[1] && 'waitingFor' !in child && 'readyRevision' !in child
		assert field(child, 'inputRevision').int() == 35 && str_field(child, 'contextDigest') == context_digest
		os.rmdir_all(sample)!

		follow_bench_copy(full, sample)!
		timer.restart()
		abort(sample, 'demo', actor, cancel)!
		withdrawn_ns := timer.elapsed().nanoseconds()
		withdrawn := read(sample, 'demo', room)!.as_map()
		assert field(withdrawn, 'revision').int() == 34 && field(withdrawn, 'activeTasks').int() == 0
		assert field(withdrawn, 'messageCount').int() == 1
		stop := field(withdrawn, 'entries').as_array().last().as_map()
		assert str_field(stop, 'action') == 'abort' && str_field(stop, 'taskId') == ids[0]
		assert field(stop, 'withdrawn').as_array() == strings_any(ids[1..])
		stopped := field(withdrawn, 'tasks').as_array()
		assert stopped.len == 32
		for n, item in stopped {
			task := item.as_map()
			assert str_field(task, 'id') == ids[n] && str_field(task, 'status') == 'aborted'
			assert 'waitingFor' !in task && 'readyRevision' !in task
			if n > 0 {
				assert str_field(task, 'reason') == 'predecessor_withdrawn'
			}
		}
		os.rmdir_all(sample)!
		if i >= 10 {
			placement << placed_ns
			withdrawal << withdrawn_ns
		}
	}
	println(encode(json2.Any({
		'warmup':       json2.Any(10)
		'placement':    follow_bench_stats(placement)
		'withdrawal31': follow_bench_stats(withdrawal)
	})))
}

// Measure the cost of settling unrelated work as the queue fills.
fn test_independent_vroom_settlements() ! {
	if os.getenv('HASHISH_INDEPENDENT_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'independent-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	base := os.join_path(root, 'seed')
	room := rand.uuid_v4()
	actor := 'mapper@' + sha('isolated settlement')
	mut create := follow_bench_request(room, 0, 'create')
	create['title'] = 'Concurrent tasks'
	apply(base, 'demo', actor, create)!
	mut ids := []string{}
	for n in 1 .. 33 {
		mut request := follow_bench_request(room, n, 'generate')
		request['prompt'] = 'Question ' + n.str()
		request['provider'] = 'local_reply'
		request['contextDigest'] = sha('initial')
		request['policyDigest'] = sha('approved')
		receipt := generate(base, 'demo', actor, request)!
		ids << str_field(receipt.as_map(), 'taskId')
		if n !in [1, 8, 32] { continue }
		full := os.join_path(root, 'full-' + n.str())
		follow_bench_copy(base, full)!
		job := claim(full, 'demo', actor, room, ids[0])!.as_map()
		lease := str_field(job, 'lease')
		reply := {
			'model':        json2.Any('local.model')
			'text':         'First answer'
			'inputTokens':  2
			'outputTokens': 2
		}
		mut samples := []i64{}
		for i in 0 .. 110 {
			target := os.join_path(root, 'sample-' + n.str() + '-' + i.str())
			follow_bench_copy(full, target)!
			timer := time.new_stopwatch()
			respond(target, 'demo', actor, room, ids[0], lease, reply)!
			ns := timer.elapsed().nanoseconds()
			if i >= 10 { samples << ns }
			state := read(target, 'demo', room)!.as_map()
			assert field(state, 'activeTasks').int() == n - 1
			assert field(state, 'messageCount').int() == n + 1
		}
		println(encode({
			'jobs':   json2.Any(n)
			'settle': follow_bench_stats(samples)
		}))
	}
}
