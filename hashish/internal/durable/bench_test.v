module durable

import hashish.internal.chord
import hashish.internal.model { AttemptUsage, ModelFailure, encode, field, sha, str_field }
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

fn bench_turn(id string, revision int, provider string) map[string]json2.Any {
	mut args := bench_edit(id, revision, 'generate')
	args['provider'] = provider
	args['prompt'] = 'q'.repeat(256)
	args['contextDigest'] = sha('benchmark packet')
	args['policyDigest'] = sha('benchmark policy')
	return args
}

// Measure persistence only. An explicit reply fixture and fixed digests
// exclude inference, packet encoding, policy evaluation and network latency.
// Alternate a healthy turn with a simulated worker crash in the same room.
fn test_generation_benchmark() ! {
	if os.getenv('HASHISH_DURABLE_TURN_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'turn-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('demo')
	mut allowed := []string{}
	for i in 0 .. 16 {
		room := rand.uuid_v4()
		mut start := bench_edit(room, 0, 'create')
		start['title'] = 'Queue ' + i.str()
		apply(root, 'queue', actor, start)!
		provider := if i < 8 { 'model.revoked' } else { 'model.local' }
		generate(root, 'queue', actor, bench_turn(room, 1, provider))!
		if i >= 8 { allowed << room }
	}
	id := rand.uuid_v4()
	mut start := bench_edit(id, 0, 'create')
	start['title'] = 'Turns'
	apply(root, 'turns', actor, start)!
	for i in 1 .. 65 {
		mut note := bench_edit(id, i, 'message')
		note['message'] = 'm'.repeat(512)
		apply(root, 'turns', actor, note)!
	}
	reply := {
		'text': json2.Any('a'.repeat(512))
		'model': json2.Any('fixture:1')
		'inputTokens': json2.Any(8192)
		'outputTokens': json2.Any(128)
	}
	mut discovered := []i64{}
	mut generation := []i64{}
	mut claiming := []i64{}
	mut historical := []i64{}
	mut settlement := []i64{}
	mut lifecycle := []i64{}
	mut recovery := []i64{}
	mut resumed := []i64{}
	mut revision := 65
	mut timer := time.new_stopwatch()
	mut total := time.new_stopwatch()
	for i in 0 .. 220 {
		interrupted := i % 2 == 1
		if !interrupted {
			timer.restart()
			ready := pending_for(root, 'queue', actor, 8, ['model.local'])!
			elapsed := timer.elapsed().nanoseconds()
			assert ready.len == 8 && ready.all(str_field(it.as_map(), 'id') in allowed)
			if i >= 20 { discovered << elapsed }
		}
		args := bench_turn(id, revision, 'model.local')
		total.restart()
		timer.restart()
		ack := generate(root, 'turns', actor, args)!
		generation_ns := timer.elapsed().nanoseconds()
		task_id := str_field(ack.as_map(), 'taskId')
		if interrupted {
			// Commit an expired lease, skip the 90-second idle period and
			// start recovery timing just before the replacement worker claims.
			checkpoint(root, 'turns', actor, id, task_id, .claim, '', {}, false, 1000)!
			total.restart()
		}
		timer.restart()
		task := claim(root, 'turns', actor, id, task_id)!.as_map()
		claim_ns := timer.elapsed().nanoseconds()
		point := field(task, 'inputRevision').int()
		lease := str_field(task, 'lease')
		timer.restart()
		context := read_context_at(root, 'turns', id, point, 32768)!
		context_ns := timer.elapsed().nanoseconds()
		timer.restart()
		done := respond(root, 'turns', actor, id, task_id, lease, reply)!
		settle_ns := timer.elapsed().nanoseconds()
		total_ns := total.elapsed().nanoseconds()
		assert field(task, 'attempt').int() == if interrupted { 2 } else { 1 }
		assert point == revision && field(context.as_map(), 'revision').int() == point
		assert field(context.as_map(), 'messageCount').int() == 64 + 2 * i
		assert field(context.as_map(), 'omittedEntries').int() > 0
		assert str_field(done.as_map(), 'status') == 'completed'
		revision += if interrupted { 4 } else { 3 }
		if i < 20 { continue }
		if interrupted {
			recovery << claim_ns
			resumed << total_ns
		} else {
			generation << generation_ns
			claiming << claim_ns
			historical << context_ns
			settlement << settle_ns
			lifecycle << total_ns
		}
	}
	stats := chord.metrics(root, 'turns')!
	assert field(stats.as_map(), 'commits').int() == 835
	assert pending(root, 'turns', actor, 1)!.len == 0
	meter := usage(root, 'turns', sha('demo'))!
	assert field(meter.as_map(), 'responses').i64() == 220
	assert field(meter.as_map(), 'inputTokens').i64() == 220 * 8192
	assert field(meter.as_map(), 'outputTokens').i64() == 220 * 128
	println(encode(json2.Any({
		'discovery16Rooms': sample_stats(discovered)
		'generate': sample_stats(generation)
		'claim': sample_stats(claiming)
		'readContextAt32KiB': sample_stats(historical)
		'respond': sample_stats(settlement)
		'turnLifecycle': sample_stats(lifecycle)
		'reclaimExpired': sample_stats(recovery)
		'resumeLifecycle': sample_stats(resumed)
		'turnStorage': stats
		'queueStorage': chord.metrics(root, 'queue')!
	})))
}

// Alternate which product runs first. Both perform exactly the same
// generation, claim and settlement with and without four progress commits.
fn test_preview_benchmark() ! {
	if os.getenv('HASHISH_PREVIEW_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'preview-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('demo')
	products := ['plain', 'streamed']
	ids := [rand.uuid_v4(), rand.uuid_v4()]
	for index, product in products {
		mut start := bench_edit(ids[index], 0, 'create')
		start['title'] = 'Turn progress'
		apply(root, product, actor, start)!
	}
	content := 'a'.repeat(1024)
	reply := {
		'text': json2.Any(content)
		'model': json2.Any('fixture:1')
		'inputTokens': json2.Any(8192)
		'outputTokens': json2.Any(256)
	}
	mut timings := [][]i64{len:2}
	mut updates := []i64{}
	mut total := time.new_stopwatch()
	mut timer := time.new_stopwatch()
	for i in 0 .. 55 {
		for j in 0 .. 2 {
			index := (i + j) % 2
			id := ids[index]
			product := products[index]
			args := bench_turn(id, 1 + i * (3 + 4 * index), 'model.local')
			total.restart()
			task_id := str_field(generate(root, product, actor, args)!.as_map(), 'taskId')
			lease := str_field(claim(root, product, actor, id, task_id)!.as_map(), 'lease')
			if index == 1 {
				for size in [256, 512, 768, 1024] {
					timer.restart()
					preview(root, product, actor, id, task_id, lease, 'fixture:1', content[..size])!
					if i >= 5 { updates << timer.elapsed().nanoseconds() }
				}
			}
			done := respond(root, product, actor, id, task_id, lease, reply)!
			if i >= 5 { timings[index] << total.elapsed().nanoseconds() }
			assert str_field(done.as_map(), 'status') == 'completed' && 'preview' !in done.as_map()
		}
	}
	mut result := {'checkpoint': sample_stats(updates)}
	for index, product in products {
		result[product] = sample_stats(timings[index])
		stats := chord.metrics(root, product)!
		assert field(stats.as_map(), 'commits').int() == 1 + 55 * (3 + 4 * index)
		assert field(usage(root, product, sha('demo'))!.as_map(), 'responses').i64() == 55
		room := read(root, product, ids[index])!.as_map()
		assert field(room, 'messageCount').int() == 110
		result[product + 'Storage'] = stats
	}
	measure_retries(root, actor, reply, 'delays', mut result)!
	measure_retries(root, actor, reply, 'metered', mut result)!
	println(encode(json2.Any(result)))
}

// Use wall time for SQLite costs and an injected clock for eligibility.
// Both the early rejection and the successful claim reopen the task.
fn measure_retries(root string, actor string, reply map[string]json2.Any, product string,
	mut result map[string]json2.Any) ! {
	id := rand.uuid_v4()
	mut start := bench_edit(id, 0, 'create')
	start['title'] = 'Delayed recovery'
	apply(root, product, actor, start)!
	metered := product == 'metered'
	mut signal := map[string]json2.Any{}
	if metered {
		signal['attemptUsage'] = failure_usage(ModelFailure{
			http_status: 429
			usage:       AttemptUsage{'fixture:1', 19, 2}
		})!
	}
	mut schedule := []i64{}
	mut early := []i64{}
	mut resume := []i64{}
	mut timer := time.new_stopwatch()
	for i in 0 .. 110 {
		mut args := bench_turn(id, 1 + i * 5, 'model.local')
		args['retryPolicy'] = {
			'enabled': json2.Any(true)
			'maxRetries': json2.Any(3)
			'baseDelayMs': json2.Any(2000)
			'maxAgentDelayMs': json2.Any(60000)
		}
		job := str_field(generate(root, product, actor, args)!.as_map(), 'taskId')
		first := checkpoint(root, product, actor, id, job, .claim, '', {}, false, 1000)!.as_map()
		lease := str_field(first, 'lease')
		timer.restart()
		wait := checkpoint(root, product, actor, id, job, .provider_error, lease, signal, true, 1001)!
		schedule_ns := timer.elapsed().nanoseconds()
		assert field(field(wait.as_map(), 'retry').as_map(), 'at').i64() == 3001
		timer.restart()
		if _ := checkpoint(root, product, actor, id, job, .claim, '', {}, false, 3000) {
			assert false
		} else {
			assert err.msg() == 'Vroom task unavailable'
		}
		early_ns := timer.elapsed().nanoseconds()
		timer.restart()
		next := checkpoint(root, product, actor, id, job, .claim, '', {}, false, 3001)!.as_map()
		resume_ns := timer.elapsed().nanoseconds()
		assert field(next, 'attempt').int() == 2 && 'retry' !in next
		checkpoint(root, product, actor, id, job, .respond, str_field(next, 'lease'), reply,
			false, 3002)!
		if i < 10 { continue }
		schedule << schedule_ns
		early << early_ns
		resume << resume_ns
	}
	assert field(usage(root, product, sha('demo'))!.as_map(), 'responses').i64() == 110
	assert field(chord.metrics(root, product)!.as_map(), 'commits').int() == 551
	if metered {
		totals := usage_report(root, product, sha('demo'))!
		failed := field(totals, 'failedUsage').as_map()
		combined := field(totals, 'reportedUsage').as_map()
		assert field(failed, 'attempts').int() == 110
		assert field(failed, 'inputTokens').int() == 2090 && field(failed, 'outputTokens').int() == 220
		assert field(combined, 'attempts').int() == 220
		assert field(combined, 'models').as_array().len == 1
		assert schedule.len == 100 && schedule.all(it > 0)
		result['meteredRetry'] = sample_stats(schedule)
		result['meteredRetryNs'] = schedule
		result['meteredStorage'] = chord.metrics(root, product)!
		return
	}
	result['scheduleRetry'] = sample_stats(schedule)
	result['scheduleRetryNs'] = schedule
	result['retryStorage'] = chord.metrics(root, product)!
	result['rejectEarly'] = sample_stats(early)
	result['resumeDue'] = sample_stats(resume)
}
