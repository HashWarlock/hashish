module durable

import hashish.internal.chord
import hashish.internal.model { encode, field, sha, str_field }
import json2
import os
import rand
import time

fn sample_stats(samples []i64) json2.Any {
	mut sorted := samples.clone()
	sorted.sort()
	mut elapsed := i64(0)
	for ns in sorted { elapsed += ns }
	n := samples.len
	return {
		'samples': json2.Any(n)
		'p50Us': json2.Any(f64(sorted[(n * 50 + 99) / 100 - 1]) / 1000)
		'p95Us': json2.Any(f64(sorted[(n * 95 + 99) / 100 - 1]) / 1000)
		'p99Us': json2.Any(f64(sorted[(n * 99 + 99) / 100 - 1]) / 1000)
		'maxUs': json2.Any(f64(sorted.last()) / 1000)
		'opsPerSecond': json2.Any(f64(n) * 1e9 / f64(elapsed))
	}
}

fn bench_edit(id string, revision int, action string) map[string]json2.Any {
	return {
		'action': json2.Any(action)
		'id': json2.Any(id)
		'requestId': json2.Any(rand.uuid_v4())
		'revision': json2.Any(revision)
	}
}

// Opt in to timing the real SQLite transactions with a disposable product.
// Expire the first worker's lease via the injected task clock; measure real
// elapsed time for recovery and the completion write, excluding idle time.
fn test_durable_benchmark() ! {
	if os.getenv('HASHISH_DURABLE_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'durable-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	id := rand.uuid_v4()
	actor := 'mapper@' + sha('demo')
	mut initial_args := bench_edit(id, 0, 'create')
	initial_args['title'] = 'Benchmark'
	apply(root, 'demo', actor, initial_args)!
	mut early := []i64{}
	mut late := []i64{}
	mut duplicate := []i64{}
	mut pages := []i64{}
	mut full := []i64{}
	mut window := []i64{}
	mut recovery := []i64{}
	mut settlement := []i64{}
	mut timer := time.new_stopwatch()
	for i in 0 .. 1024 {
		mut message := bench_edit(id, i + 1, 'message')
		message['message'] = 'x'.repeat(1024)
		timer.restart()
		ack := apply(root, 'demo', actor, message)!
		ns := timer.elapsed().nanoseconds()
		assert field(ack.as_map(), 'revision').int() == i + 2
		if i >= 24 && i < 124 { early << ns }
		if i >= 924 {
			late << ns
			timer.restart()
			retry := apply(root, 'demo', actor, message)!
			duplicate << timer.elapsed().nanoseconds()
			assert retry == ack
		}
	}
	for _ in 0 .. 100 {
		timer.restart()
		page := watch(root, 'demo', id, 925, 100)!
		pages << timer.elapsed().nanoseconds()
		assert page.len == 100 && field(page.last().as_map(), 'revision').int() == 1025
		timer.restart()
		state := read(root, 'demo', id)!
		full << timer.elapsed().nanoseconds()
		assert field(state.as_map(), 'entries').as_array().len == 1025
		timer.restart()
		view := read_context(root, 'demo', id, 32768)!
		window << timer.elapsed().nanoseconds()
		assert field(view.as_map(), 'entries').as_array().len == 30
		assert field(view.as_map(), 'omittedEntries').int() == 994
	}
	packet := {
		'digest': json2.Any(sha('demo'))
		'bytes': json2.Any(1024)
		'evidenceCount': json2.Any(1)
		'omitted': json2.Any(0)
	}
	for i in 0 .. 110 {
		mut args := bench_edit(id, 1025 + 4 * i, 'submit')
		args['target'] = 'product:demo'
		args['hash'] = sha('demo')
		args['skill'] = 'brief'
		queued := submit(root, 'demo', actor, args)!
		task_id := str_field(queued.as_map(), 'taskId')
		checkpoint(root, 'demo', actor, id, task_id, .claim, '', {}, false, 1000)!
		timer.restart()
		worker := claim(root, 'demo', actor, id, task_id)!
		claim_ns := timer.elapsed().nanoseconds()
		assert field(worker.as_map(), 'attempt').int() == 2
		lease := str_field(worker.as_map(), 'lease')
		timer.restart()
		done := complete(root, 'demo', actor, id, task_id, lease, packet)!
		complete_ns := timer.elapsed().nanoseconds()
		assert str_field(done.as_map(), 'status') == 'completed'
		if i >= 10 {
			recovery << claim_ns
			settlement << complete_ns
		}
	}
	stats := chord.metrics(root, 'demo')!
	assert field(stats.as_map(), 'commits').int() == 1465
	println(encode(json2.Any({
		'appendEarly': sample_stats(early)
		'appendLate': sample_stats(late)
		'duplicate': sample_stats(duplicate)
		'watch100': sample_stats(pages)
		'read1025': sample_stats(full)
		'context32KiB': sample_stats(window)
		'reclaimExpired': sample_stats(recovery)
		'settle': sample_stats(settlement)
		'storage': stats
	})))
}
