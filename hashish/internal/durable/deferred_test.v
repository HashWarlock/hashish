module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, parse_json, sha, str_field }
import json2
import os
import rand
import time

fn deferred_policy() !json2.Any {
	return parse_json('{"enabled":true,"maxRetries":3,"baseDelayMs":2000,"maxAgentDelayMs":60000}')!
}

fn poll_checkpoint(at i64, count int) map[string]json2.Any {
	return {
		'from':       json2.Any(at)
		'previousAt': i64(0)
		'at':         at
		'delayMs':    0
		'count':      count
	}
}

fn polling_task(attempt int, policy json2.Any, previous i64) map[string]json2.Any {
	mut task := {
		'kind':              json2.Any('generation')
		'providerRequestId': rand.uuid_v4()
		'status':            'running'
		'leaseUntil':        0
		'maxPolls':          12
		'attempt':           attempt
		'retryPolicy':       policy
	}
	if previous > 0 { task['deferred'] = poll_checkpoint(previous, 1) }
	return task
}

fn test_pinned_generation_poll_timing_and_interrupted_recovery() ! {
	oracle := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-deferred.json').to_string())!.as_map()
	cases := field(oracle, 'cases').as_array()
	assert cases.len == 56
	for raw in cases {
		item := raw.as_map()
		attempt := field(item, 'attempt').int()
		previous := field(item, 'previous').i64()
		mut task := polling_task(attempt, deferred_policy()!, previous)
		explicit := field(item, 'delay').int()
		delay := if explicit < 0 { field(oracle, 'defaultPollMs').int() } else { explicit }
		schedule_poll(mut task, field(item, 'now').i64(), delay)!
		at := field(item, 'pollAt').i64()
		assert poll_at(task, attempt)! == at
		assert claim_decision(task, true, at - 1)! == field(item, 'earlyFetches').int()
		assert claim_decision(task, true, at)! == field(item, 'dueFetches').int()
		assert claim_decision(task, false, at)! == 0
		start_attempt(mut task, attempt, at)!
		assert field(task, 'attempt').int() == attempt
	}
	interruptions := field(oracle, 'interruptions').as_array()
	assert interruptions.len == 28
	mut resumed := 0
	for raw in interruptions {
		item := raw.as_map()
		attempt := field(item, 'attempt').int()
		mut task := polling_task(attempt, field(item, 'policy'), field(item, 'pollAt').i64())
		identity := str_field(task, 'providerRequestId')
		schedule_generation(mut task, field(item, 'now').i64(), true, true, 0)!
		until := field(item, 'until').i64()
		if until == 0 {
			assert str_field(task, 'status') == 'failed'
			assert str_field(task, 'reason') == str_field(item, 'reason') && 'retry' !in task
			continue
		}
		resumed++
		assert field(field(task, 'retry').as_map(), 'at').i64() == until
		assert claim_decision(task, true, until - 1)! == 0
		assert claim_decision(task, true, until)! == 1
		start_attempt(mut task, attempt, until)!
		assert field(task, 'attempt').int() == field(item, 'nextAttempt').int()
		assert field(field(task, 'deferred').as_map(), 'at').i64() == field(item, 'resumedAt').i64()
		assert field(item, 'sameHandle').bool() && identity == str_field(task, 'providerRequestId')
	}
	assert resumed == 18
}

fn test_poll_rejects_unreviewed_or_modified_deadlines() ! {
	mut task := polling_task(1, deferred_policy()!, 0)
	schedule_poll(mut task, 3000, 5000)!
	assert claim_decision(task, true, 8000)! == 1
	for name in ['at','from','delayMs','previousAt','count'] {
		mut altered := task.clone()
		mut poll := field(task, 'deferred').as_map().clone()
		poll[name] = if name == 'count' { 12 } else { 31 }
		altered['deferred'] = poll
		if _ := claim_decision(altered, true, 9000) { assert false, name }
	}
	for key in ['maxPolls','providerRequestId','retryPolicy','kind'] {
		mut altered := task.clone()
		altered.delete(key)
		if _ := claim_decision(altered, true, 9000) { assert false, key }
	}
	for n in [-1, 0, 257] {
		if _ := poll_limit(json2.Any(n)) { assert false }
	}
	assert contracts.poll_deadline(1, 0, -1) == 0
	assert contracts.poll_deadline(1, 0, 600001) == 0
	assert contracts.poll_deadline(9007199254740991, 0, 1) == 0
	assert contracts.poll_deadline(1, 9007199254740991, 0) == 0
	assert contracts.generation_attempt(9, true, false) == 9
	assert contracts.generation_attempt(9, true, true) == 0
}

fn create_poll_room(root string, actor string, job string, limit int) !string {
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision': 0
		'action': 'create'
		'title': 'Pending reply'
	})!
	generate(root, 'shop', actor, {
		'action': json2.Any('generate')
		'id': id
		'requestId': job
		'revision': 1
		'provider': 'wait'
		'prompt': 'Review the route.'
		'contextDigest': sha('context')
		'policyDigest': sha('policy')
		'retryPolicy': deferred_policy()!
		'maxPolls': limit
	})!
	return id
}

fn test_live_poll_lease_discovery_graph_recovery_and_usage() ! {
	root := os.join_path(os.temp_dir(), 'deferred-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('poller')
	actor := 'mapper@' + user
	job := rand.uuid_v4()
	id := create_poll_room(root, actor, job, 3)!
	now := time.now().unix_milli()
	start := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, now)!.as_map()
	lease := str_field(start, 'lease')
	key := str_field(start, 'providerRequestId')
	assert key != '' && key != job
	other := create_poll_room(root, actor, job, 3)!
	other_task := claim(root, 'shop', actor, other, job)!.as_map()
	assert str_field(other_task, 'providerRequestId') != key
	for delay in [-1,600001] {
		if _ := defer_generation(root, 'shop', actor, id, job, lease, delay) { assert false }
	}
	at := now + 600000
	checkpoint(root, 'shop', actor, id, job, .deferred, lease, {'delayMs': json2.Any(600000)}, false, now)!
	visible := task_info(root, 'shop', id, job)!.as_map()
	assert 'lease' !in visible && 'providerRequestId' !in visible
	assert !encode(read(root, 'shop', id)!).contains(key)
	assert pending_in_room(root, 'shop', actor, id, 1, ['wait'])!.len == 0
	graph := room_task_graph(root, 'shop', id)!.as_map()
	node := field(graph, 'nodes').as_array()[0].as_map()
	assert str_field(node, 'status') == 'sleeping' && field(node, 'pollAt').i64() == at
	assert 'retryAt' !in node && !encode(graph).contains(key)
	if _ := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, at - 1) { assert false }
	active := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, at)!.as_map()
	assert str_field(active, 'providerRequestId') == key && field(active, 'attempt').int() == 1
	lost := str_field(active, 'lease')
	assert lost != lease
	expiry := field(active, 'leaseUntil').i64()
	dead := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, expiry)!.as_map()
	assert 'retry' in dead && 'deferred' in dead
	assert field(field(dead, 'retry').as_map(), 'at').i64() == expiry + 2000
	if _ := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, expiry + 1999) { assert false }
	resumed := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, expiry + 2000)!.as_map()
	assert str_field(resumed, 'providerRequestId') == key && field(resumed, 'attempt').int() == 2
	assert field(field(resumed, 'deferred').as_map(), 'count').int() == 2
	for stale in [lease, lost] {
		if _ := defer_generation(root, 'shop', actor, id, job, stale, 1) { assert false }
	}
	result := respond(root, 'shop', actor, id, job, str_field(resumed, 'lease'), {
		'model': json2.Any('demo')
		'text': 'The route is ready.'
		'inputTokens': 10
		'outputTokens': 3
	})!.as_map()
	assert 'deferred' !in result && 'providerRequestId' !in result
	// SQLite rehydrates whole numbers into json2's persisted integer type.
	assert digest(claim(root, 'shop', actor, id, job)!) == digest(result)
	assert field(usage(root, 'shop', user)!.as_map(), 'responses').int() == 1
	assert field(read(root, 'shop', id)!.as_map(), 'messageCount').int() == 2
}

fn test_poll_cap_cancel_and_preview_do_not_spend_usage() ! {
	root := os.join_path(os.temp_dir(), 'deferred-end-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('reviewer')
	actor := 'mapper@' + user
	for stop in ['cap', 'abort', 'preview', 'interrupted'] {
		job := rand.uuid_v4()
		id := create_poll_room(root, actor, job, 1)!
		lease := str_field(claim(root, 'shop', actor, id, job)!.as_map(), 'lease')
		defer_generation(root, 'shop', actor, id, job, lease, 0)!
		assert pending_in_room(root, 'shop', actor, id, 1, ['wait'])!.len == 1
		task := claim(root, 'shop', actor, id, job)!.as_map()
		owner := str_field(task, 'lease')
		check_generation_lease(root, 'shop', actor, id, job, owner)!
		if _ := check_generation_lease(root, 'shop', actor, id, job, lease) { assert false }
		if _ := check_generation_lease(root, 'shop', 'other@' + user, id, job, owner) { assert false }
		calls := chan string{cap: 4}
		hooks := GenerationHooks{
			cancel_enabled: fn (_ map[string]json2.Any) bool { return true }
			cancel:         fn [calls] (prior map[string]json2.Any, _ i64) bool {
				calls <- str_field(prior, 'providerRequestId')
				return true
			}
		}
		match stop {
			'cap' { defer_generation(root, 'shop', actor, id, job, owner, 0, hooks)! }
			'interrupted' { checkpoint(root, 'shop', actor, id, job, .interrupt, owner, {}, true, 0, hooks)! }
			'preview' {
				preview(root, 'shop', actor, id, job, owner, 'demo', 'Preview')!
				if _ := defer_generation(root, 'shop', actor, id, job, owner, 0) { assert false }
				fail(root, 'shop', actor, id, job, owner, false)!
			}
			else {
				args := {
					'id': json2.Any(id)
					'requestId': rand.uuid_v4()
					'action': 'abort'
					'revision': 5
					'taskId': job
				}
				receipt := abort(root, 'shop', actor, args, hooks)!
				assert digest(abort(root, 'shop', actor, args, hooks)!) == digest(receipt)
				if _ := defer_generation(root, 'shop', actor, id, job, owner, 0) { assert false }
			}
		}
		if _ := check_generation_lease(root, 'shop', actor, id, job, owner) { assert false }
		final_task := claim(root, 'shop', actor, id, job, hooks)!.as_map()
		if stop != 'preview' {
			assert calls.len == 1
			cancelled := <-calls
			assert cancelled == str_field(task, 'providerRequestId')
		}
		assert calls.len == 0
		if stop == 'abort' {
			assert str_field(final_task, 'status') == 'aborted'
		} else {
			assert str_field(final_task, 'status') == 'failed'
			if stop != 'preview' { assert str_field(final_task, 'reason') == 'poll_limit' }
		}
		assert 'providerRequestId' !in final_task && 'deferred' !in final_task && 'retry' !in final_task
		assert field(read(root, 'shop', id)!.as_map(), 'activeTasks').int() == 0
	}
	assert field(usage(root, 'shop', user)!.as_map(), 'responses').int() == 0
}

// Replay Pi's six cancellation traces with a simulated provider. Read back
// the room from inside the callback to check commit order independently.
fn test_pinned_deferred_cancellation_at_rest_and_in_retry() ! {
	oracle := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-deferred.json').to_string())!.as_map()
	cases := field(oracle, 'cancellations').as_array()
	assert cases.len == 6
	root := os.join_path(os.temp_dir(), 'deferred-cancel-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('reviewer')
	for row in cases {
		item := row.as_map()
		provider := str_field(item, 'provider')
		job := rand.uuid_v4()
		id := create_poll_room(root, actor, job, 4)!
		start := claim(root, 'shop', actor, id, job)!.as_map()
		identity := str_field(start, 'providerRequestId')
		defer_generation(root, 'shop', actor, id, job, str_field(start, 'lease'), 0)!
		if str_field(item, 'phase') == 'retry' {
			task := claim(root, 'shop', actor, id, job)!.as_map()
			checkpoint(root, 'shop', actor, id, job, .interrupt, str_field(task, 'lease'), {}, true, 0)!
		}
		calls := chan string{cap: 4}
		reports := chan string{cap: 4}
		hooks := if provider == 'missing' {
			GenerationHooks{}
		} else {
			GenerationHooks{
				cancel_enabled: fn (_ map[string]json2.Any) bool { return true }
				cancel:         fn [root, id, job, provider, calls, reports] (task map[string]json2.Any, _ i64) bool {
					saved := task_info(root, 'shop', id, job) or { panic(err) }
					assert str_field(saved.as_map(), 'status') == 'aborted'
					calls <- str_field(task, 'providerRequestId')
					if provider == 'throws' { reports <- 'failure' }
					return provider != 'throws'
				}
			}
		}
		room := read(root, 'shop', id)!.as_map()
		args := {
			'id': json2.Any(id)
			'requestId': rand.uuid_v4()
			'revision': field(room, 'revision')
			'action': 'abort'
			'taskId': job
		}
		abort(root, 'shop', actor, args, hooks)!
		abort(root, 'shop', actor, args, hooks)!
		assert calls.len == field(item, 'calls').int()
		if calls.len > 0 {
			key := <-calls
			assert key == identity
		}
		assert reports.len == field(item, 'reports').int()
		assert str_field(task_info(root, 'shop', id, job)!.as_map(), 'status') == str_field(item, 'reason')
	}
}

fn test_reconcile_after_missing_ack_uses_only_the_committed_poll() ! {
	root := os.join_path(os.temp_dir(), 'vroom-reconcile-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('operator')
	actor := 'mapper@' + user
	pin := sha('policy')
	for stop in ['abort', 'poll_limit'] {
		job := rand.uuid_v4()
		id := create_poll_room(root, actor, job, 1)!
		start := claim(root, 'shop', actor, id, job)!.as_map()
		identity := str_field(start, 'providerRequestId')
		defer_generation(root, 'shop', actor, id, job, str_field(start, 'lease'), 0)!
		assert pending_in_room(root, 'shop', actor, id, 1, ['wait'], pin: sha('other'))!.len == 0
		assert pending_in_room(root, 'shop', actor, id, 1, ['other'], pin: pin)!.len == 0
		assert pending_in_room(root, 'shop', actor, id, 1, ['wait'], pin: pin)!.len == 1
		denied := GenerationHooks{
			authorize: fn (_ map[string]json2.Any) !bool { return false }
		}
		before := digest(read(root, 'shop', id)!)
		if _ := claim(root, 'shop', actor, id, job, denied) {
			assert false
		}
		assert digest(read(root, 'shop', id)!) == before
		task := claim(root, 'shop', actor, id, job)!.as_map()
		if _ := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false,
			field(task, 'leaseUntil').i64(), denied) {
			assert false
		}
		assert str_field(task_info(root, 'shop', id, job)!.as_map(), 'status') == 'running'
		calls := chan string{cap: 4}
		deadlines := chan i64{cap: 4}
		hooks := GenerationHooks{
			cancel_enabled: fn (_ map[string]json2.Any) bool { return true }
			cancel:         fn [calls, deadlines] (prior map[string]json2.Any, until i64) bool {
				calls <- str_field(prior, 'providerRequestId')
				deadlines <- until
				return calls.len == 2
			}
		}
		if stop == 'abort' {
			abort(root, 'shop', actor, {
				'id':        json2.Any(id)
				'requestId': rand.uuid_v4()
				'action':    'abort'
				'revision':  5
				'taskId':    job
			}, hooks)!
		} else {
			defer_generation(root, 'shop', actor, id, job, str_field(task, 'lease'), 0, hooks)!
		}
		assert calls.len == 1 && deadlines.len == 1
		until := <-deadlines
		closed := read(root, 'shop', id)!
		assert !encode(closed).contains(identity)
		assert field(closed.as_map(), 'activeTasks').int() == 0
		assert !encode(room_task_graph(root, 'shop', id)!).contains(identity)
		intent := chord.DeliveryIntent{ owner: actor, binding: pin, item: job }
		at := fn [until] () i64 { return until }
		assert !deliver_cancel_at(root, 'shop', id, chord.DeliveryIntent{ ...intent, owner: 'peer@' + user }, at, hooks)!
		assert !deliver_cancel_at(root, 'shop', id, chord.DeliveryIntent{ ...intent, binding: sha('other') }, at, hooks)!
		assert !deliver_cancel_at(root, 'shop', id, intent, fn [until] () i64 { return until - 1 }, hooks)!
		assert calls.len == 1
		assert deliver_cancel_at(root, 'shop', id, intent, at, hooks)!
		assert !deliver_cancel_at(root, 'shop', id, intent, at, hooks)!
		assert calls.len == 2
		for _ in 0 .. 2 {
			sent := <-calls
			assert sent == identity
		}
		assert digest(read(root, 'shop', id)!) == digest(closed)
		assert chord.due_delivery(root, 'shop', actor, pin, '', until + 300000)!.revision == 0
		assert field(usage(root, 'shop', user)!.as_map(), 'responses').int() == 0
	}
}

fn test_private_ticket_cannot_be_downgraded_replayed_or_retired_before_commit() ! {
	root := os.join_path(os.temp_dir(), 'deferred-vault-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('reader')
	id := rand.uuid_v4()
	job := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision': 0
		'action': 'create'
		'title': 'Ticket test'
	})!
	generate(root, 'shop', actor, {
		'action': json2.Any('generate')
		'id': id
		'requestId': job
		'revision': 1
		'provider': 'wait'
		'modelId': 'demo.wait'
		'prompt': 'Review the route.'
		'contextDigest': sha('context')
		'policyDigest': sha('policy')
		'retryPolicy': deferred_policy()!
		'maxPolls': 4
	})!
	first := claim(root, 'shop', actor, id, job)!.as_map()
	lease := str_field(first, 'lease')
	old := rand.uuid_v4()
	next := rand.uuid_v4()
	retired := chan string{cap: 4}
	hooks := GenerationHooks{
		retire: fn [retired] (_ string, _ string, previous map[string]json2.Any) {
			retired <- str_field(previous, 'providerTicket')
		}
	}
	if _ := defer_with_ticket(root, 'shop', actor, id, job, lease, 0, 'provider-x', hooks) { assert false }
	defer_with_ticket(root, 'shop', actor, id, job, lease, 0, old, hooks)!
	for view in [task_info(root, 'shop', id, job)!, read(root, 'shop', id)!, room_task_graph(root, 'shop', id)!] {
		assert !encode(view).contains(old) && !encode(view).contains('providerTicket')
	}
	denied := GenerationHooks{authorize: fn (_ map[string]json2.Any) !bool { return false }}
	if _ := claim(root, 'shop', actor, id, job, denied) { assert false }
	second := claim(root, 'shop', actor, id, job, hooks)!.as_map()
	assert field(field(second, 'deferred').as_map(), 'count').int() == 1
	assert str_field(second, 'providerTicket') == old
	active := str_field(second, 'lease')
	if _ := defer_generation(root, 'shop', actor, id, job, active, 0, hooks) { assert false }
	if _ := defer_with_ticket(root, 'shop', actor, id, job, lease, 0, next, hooks) { assert false }
	assert retired.len == 0
	defer_with_ticket(root, 'shop', actor, id, job, active, 0, next, hooks)!
	assert retired.len == 1
	first_retired := <-retired
	assert first_retired == old
	room := read(root, 'shop', id)!.as_map()
	args := {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision': field(room, 'revision')
		'action': 'abort'
		'taskId': job
	}
	abort(root, 'shop', actor, args, hooks)!
	abort(root, 'shop', actor, args, hooks)!
	assert retired.len == 1
	second_retired := <-retired
	assert second_retired == next
}
