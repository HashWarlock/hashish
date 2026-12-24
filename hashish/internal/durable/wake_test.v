module durable

import hashish.internal.model { digest, encode, field, sha, str_field }
import json2
import os
import rand
import time

const wake_owner = 'mapper@sha256:' + 'a'.repeat(64)
const wake_other = 'mapper@sha256:' + 'b'.repeat(64)

fn wake_input(root string) !map[string]json2.Any {
	id := rand.uuid_v4()
	apply(root, 'shop', wake_owner, {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'action': 'create'
		'revision': 0
		'title': 'Release window'
	})!
	return {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision': 1
		'action': 'generate'
		'provider': 'wait'
		'prompt': 'Review the shipping schedule.'
		'contextDigest': sha('before')
		'policyDigest': sha('approved')
	}
}

fn wake_release(args map[string]json2.Any) map[string]json2.Any {
	return {
		'id': field(args, 'id')
		'action': json2.Any('release')
		'requestId': rand.uuid_v4()
		'revision': 2
		'taskId': field(args, 'requestId')
	}
}

fn wake_node(root string, id string) !map[string]json2.Any {
	graph := room_task_graph(root, 'shop', id)!.as_map()
	nodes := field(graph, 'nodes').as_array()
	assert nodes.len == 1
	assert !encode(graph).contains('memos')
	return nodes.first().as_map()
}

fn test_timed_generation_claim_fences_and_hidden_message_until_the_deadline() ! {
	root := os.join_path(os.temp_dir(), 'wake-time-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut args := wake_input(root)!
	id := str_field(args, 'id')
	job := str_field(args, 'requestId')
	at := time.now().unix_milli() + 60000
	args['wakeAt'] = at
	first := generate(root, 'shop', wake_owner, args)!
	assert digest(generate(root, 'shop', wake_owner, args)!) == digest(first)
	assert pending_in_room(root, 'shop', wake_owner, id, 1, ['wait'])!.len == 0
	if _ := release_generation(root, 'shop', wake_owner, wake_release(args)) { assert false }
	if _ := checkpoint(root, 'shop', wake_owner, id, job, .claim, '', {}, false, at - 1) { assert false }
	if _ := checkpoint(root, 'shop', wake_other, id, job, .claim, '', {}, false, at) { assert false }
	node := wake_node(root, id)!
	assert str_field(node, 'status') == 'sleeping' && field(node, 'wakeAt').i64() == at
	assert 'waitForRelease' !in node && 'retryAt' !in node
	assert !encode(read_context_at(root, 'shop', id, 2, 32768)!).contains('shipping schedule')
	before := read(root, 'shop', id)!.as_map()
	assert field(before, 'messageCount').int() == 0
	assert str_field(field(before, 'entries').as_array().last().as_map(), 'action') == 'hold'
	assert !encode(watch(root, 'shop', id, 0, 10)!).contains('shipping schedule')
	claimed := checkpoint(root, 'shop', wake_owner, id, job, .claim, '', {}, false, at)!.as_map()
	assert field(claimed, 'attempt').int() == 1 && 'wakeAt' !in claimed
	if _ := checkpoint(root, 'shop', wake_owner, id, job, .claim, '', {}, false, at) { assert false }
	later := checkpoint(root, 'shop', wake_owner, id, job, .claim, '', {}, false,
		field(claimed, 'leaseUntil').i64())!.as_map()
	assert field(later, 'attempt').int() == 2
	assert str_field(later, 'lease') != str_field(claimed, 'lease')
	view := read(root, 'shop', id)!.as_map()
	assert field(view, 'messageCount').int() == 1 && field(view, 'tasks').as_array().len == 1
	entries := field(view, 'entries').as_array()
	assert entries.len == 4
	event := entries[2].as_map()
	assert str_field(event, 'action') == 'generate' && str_field(event, 'wake') == 'time'
	assert str_field(event, 'message') == str_field(args, 'prompt')
	assert str_field(entries[3].as_map(), 'action') == 'claim'
	assert encode(read_context_at(root, 'shop', id, 4, 32768)!).contains('shipping schedule')
}

fn test_release_is_one_shot_rechecks_grants_and_wins_over_late_runner() ! {
	root := os.join_path(os.temp_dir(), 'wake-release-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	for timed in [false, true] {
		mut args := wake_input(root)!
		id := str_field(args, 'id')
		job := str_field(args, 'requestId')
		at := time.now().unix_milli() + 60000
		args['waitForRelease'] = true
		if timed { args['wakeAt'] = at }
		generate(root, 'shop', wake_owner, args)!
		cmd := wake_release(args)
		if _ := apply(root, 'shop', wake_owner, cmd) { assert false }
		if _ := release_generation(root, 'shop', wake_other, cmd) { assert false }
		if _ := claim(root, 'shop', wake_owner, id, job) { assert false }
		assert pending_in_room(root, 'shop', wake_owner, id, 1, ['wait'])!.len == 0
		hooks := GenerationHooks{authorize: fn (_ map[string]json2.Any) !bool { return error('Revoked') }}
		if _ := release_generation(root, 'shop', wake_owner, cmd, hooks) { assert false }
		assert 'released' !in wake_node(root, id)!
		receipt := release_generation(root, 'shop', wake_owner, cmd)!
		assert digest(release_generation(root, 'shop', wake_owner, cmd)!) == digest(receipt)
		mut second := wake_release(args)
		second['revision'] = 3
		if _ := release_generation(root, 'shop', wake_owner, second) { assert false }
		node := wake_node(root, id)!
		assert field(node, 'released').bool() && field(node, 'waitForRelease').bool()
		assert ('wakeAt' in node) == timed
		assert pending_in_room(root, 'shop', wake_owner, id, 1, ['wait'])!.len == 1
		assert pending_in_room(root, 'shop', wake_other, id, 1, ['wait'])!.len == 0
		assert pending_in_room(root, 'shop', wake_owner, id, 1, ['other'])!.len == 0
		if _ := claim(root, 'shop', wake_owner, id, job, hooks) { assert false }
		before := read(root, 'shop', id)!.as_map()
		assert field(before, 'revision').int() == 3 && field(before, 'messageCount').int() == 0
		assert !encode(before).contains('pi.signal.') && !encode(before).contains('memos')
		active := checkpoint(root, 'shop', wake_owner, id, job, .claim, '', {}, false, at + 1)!.as_map()
		assert str_field(active, 'status') == 'running' && 'memos' !in active
		assert field(active, 'attempt').int() == 1
		assert digest(release_generation(root, 'shop', wake_owner, cmd)!) == digest(receipt)
		after := read(root, 'shop', id)!.as_map()
		assert field(after, 'revision').int() == 4 && field(after, 'tasks').as_array().len == 1
		assert str_field(field(after, 'entries').as_array().last().as_map(), 'wake') == 'signal'
	}
}

fn test_expired_and_aborted_holds_cannot_publish_prompts_or_meters() ! {
	root := os.join_path(os.temp_dir(), 'wake-end-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	for reason in ['expired', 'abort', 'released_abort'] {
		mut args := wake_input(root)!
		id := str_field(args, 'id')
		job := str_field(args, 'requestId')
		at := time.now().unix_milli() + 60000
		args['waitForRelease'] = true
		args['wakeAt'] = at
		generate(root, 'shop', wake_owner, args)!
		if reason == 'expired' {
			if _ := checkpoint(root, 'shop', wake_owner, id, job, .claim, '', {}, false, at - 1) { assert false }
			done := checkpoint(root, 'shop', wake_owner, id, job, .claim, '', {}, false, at)!.as_map()
			assert str_field(done, 'reason') == 'release_expired'
			assert 'lease' !in done && field(done, 'attempt').int() == 0
		} else {
			mut cancel := wake_release(args)
			cancel['action'] = 'abort'
			if reason == 'released_abort' {
				release_generation(root, 'shop', wake_owner, wake_release(args))!
				cancel['revision'] = 3
			}
			abort(root, 'shop', wake_owner, cancel)!
		}
		final_task := claim(root, 'shop', wake_owner, id, job)!.as_map()
		assert str_field(final_task, 'status') == if reason == 'expired' { 'failed' } else { 'aborted' }
		assert 'memos' !in final_task && 'waitForRelease' !in final_task && 'wakeAt' !in final_task
		room := read(root, 'shop', id)!.as_map()
		assert field(room, 'activeTasks').int() == 0 && field(room, 'messageCount').int() == 0
		assert !encode(field(room, 'entries')).contains('shipping schedule')
		mut late := wake_release(args)
		late['revision'] = field(room, 'revision')
		if _ := release_generation(root, 'shop', wake_owner, late) { assert false }
	}
	assert field(usage(root, 'shop', wake_owner.all_after('@'))!.as_map(), 'responses').int() == 0
}

fn test_bad_schedule_inputs_and_forged_release_state_fail_closed() ! {
	root := os.join_path(os.temp_dir(), 'wake-bad-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut request := wake_input(root)!
	for raw in [json2.Any(-1), 0, 1, 12.5, true, '7000000000000', i64(8640000000000001)] {
		mut invalid := request.clone()
		invalid['wakeAt'] = raw
		if _ := generate(root, 'shop', wake_owner, invalid) { assert false }
	}
	for raw in [json2.Any(false), 'true', 1, json2.null] {
		mut invalid := request.clone()
		invalid['waitForRelease'] = raw
		if _ := generate(root, 'shop', wake_owner, invalid) { assert false }
	}
	for key in ['released', 'memos', 'signal', 'afterTaskId'] {
		mut invalid := request.clone()
		invalid['waitForRelease'] = true
		invalid[key] = rand.uuid_v4()
		if _ := generate(root, 'shop', wake_owner, invalid) { assert false }
	}
	mut task := {
		'id': field(request, 'requestId')
		'status': json2.Any('sleeping')
		'kind': 'generation'
		'leaseUntil': 0
		'attempt': 0
		'waitForRelease': true
	}
	assert claim_decision(task, true, 100)! == 0
	for bad in ['released', 'retry', 'memos', 'providerRequestId', 'lease', 'preview', 'waitingFor'] {
		task[bad] = true
		if _ := claim_decision(task, true, 100) { assert false }
		task.delete(bad)
	}
	task['status'] = 'pending'
	if _ := claim_decision(task, true, 100) { assert false }
}

fn test_stale_holds_retire_without_publishing_and_free_next_drain() ! {
	root := os.join_path(os.temp_dir(), 'wake-stale-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	hooks := GenerationHooks{authorize: fn (_ map[string]json2.Any) !bool { return false }}
	for _ in 0 .. 8 {
		mut args := wake_input(root)!
		args['waitForRelease'] = true
		generate(root, 'shop', wake_owner, args)!
		cmd := wake_release(args)
		if _ := release_generation(root, 'shop', wake_owner, cmd, hooks) { assert false }
		release_generation(root, 'shop', wake_owner, cmd)!
	}
	regular := wake_input(root)!
	generate(root, 'shop', wake_owner, regular)!
	queue := pending_for(root, 'shop', wake_owner, 8, ['wait'])!
	assert queue.len == 8
	for item in queue {
		id := str_field(item.as_map(), 'id')
		job := str_field(item.as_map(), 'taskId')
		assert job != str_field(regular, 'requestId')
		closed := claim(root, 'shop', wake_owner, id, job, hooks)!.as_map()
		assert str_field(closed, 'reason') == 'declined'
		assert str_field(closed, 'status') == 'failed' && 'lease' !in closed
		assert field(closed, 'attempt').int() == 0 && 'memos' !in closed
		assert !encode(watch(root, 'shop', id, 0, 10)!).contains('shipping schedule')
	}
	next := pending_for(root, 'shop', wake_owner, 8, ['wait'])!
	assert next.len == 1 && str_field(next.first().as_map(), 'taskId') == str_field(regular, 'requestId')
}

fn wake_metrics(samples []i64) json2.Any {
	mut sorted := samples.clone()
	sorted.sort()
	return {
		'warmup': json2.Any(10)
		'samples': samples.len
		'p50Ns': sorted[49]
		'p95Ns': sorted[94]
		'p99Ns': sorted[98]
		'ns': json2.Any(samples.map(json2.Any(it)))
	}
}

// Two commits on disk per measured pair. Room creation, admission, replay
// checks and subsequent settlement are outside the measured interval.
fn test_release_and_claim_timing() ! {
	if os.getenv('HASHISH_WAKE_BENCH') != '1' { return }
	root := os.join_path(os.temp_dir(), 'wake-bench-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut releases := []i64{}
	mut claims := []i64{}
	mut pairs := []i64{}
	for i in 0 .. 110 {
		mut args := wake_input(root)!
		id := str_field(args, 'id')
		job := str_field(args, 'requestId')
		args['waitForRelease'] = true
		generate(root, 'shop', wake_owner, args)!
		cmd := wake_release(args)
		timer := time.new_stopwatch()
		receipt := release_generation(root, 'shop', wake_owner, cmd)!
		released := timer.elapsed().nanoseconds()
		active := claim(root, 'shop', wake_owner, id, job)!.as_map()
		pair := timer.elapsed().nanoseconds()
		assert digest(release_generation(root, 'shop', wake_owner, cmd)!) == digest(receipt)
		assert str_field(active, 'status') == 'running' && 'memos' !in active
		respond(root, 'shop', wake_owner, id, job, str_field(active, 'lease'), {
			'text': json2.Any('Done.')
			'model': 'wait'
			'inputTokens': 5
			'outputTokens': 3
		})!
		view := read(root, 'shop', id)!.as_map()
		assert field(view, 'messageCount').int() == 2 && field(view, 'revision').int() == 5
		if i >= 10 {
			releases << released
			claims << pair - released
			pairs << pair
		}
	}
	total := field(usage(root, 'shop', wake_owner.all_after('@'))!.as_map(), 'responses').int()
	assert total == 110
	println(encode(json2.Any({
		'responses': json2.Any(total)
		'release': wake_metrics(releases)
		'claim': wake_metrics(claims)
		'pair': wake_metrics(pairs)
	})))
}
