module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { AttemptUsage, ModelFailure, encode, field, parse_json, sha, str_field }
import json2
import os
import rand
import time

fn retry_cases() !map[string]json2.Any {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-retry.json').to_string()
	return parse_json(raw)!.as_map()
}

fn test_retry_decisions_against_pinned_durable_and_ai() ! {
	fixture := retry_cases()!
	codes := field(fixture, 'http').as_array()
	assert codes.len == 200
	for index, row in codes {
		item := row.as_map()
		assert field(item, 'status').int() == 400 + index
		assert contracts.retry_http(index + 400, false) == field(item, 'retryable').bool()
	}
	cases := field(fixture, 'cases').as_array()
	assert cases.len == 52
	mut scheduled := 0
	for row in cases {
		item := row.as_map()
		mut task := {
			'kind': json2.Any('generation')
			'status': json2.Any('running')
			'attempt': field(item, 'attempt')
			'leaseUntil': 0
			'retryPolicy': field(item, 'policy')
		}
		interrupted := str_field(item, 'kind') == 'interrupted'
		retryable := interrupted || contracts.retry_http(field(item, 'status').int(), false)
		start := field(item, 'from').i64()
		deadline := field(item, 'until').i64()
		schedule_generation(mut task, start, retryable, interrupted, 0)!
		assert str_field(task, 'reason') == str_field(item, 'reason')
		if deadline == 0 {
			assert str_field(task, 'status') == 'failed' && 'retry' !in task
			assert claim_decision(task, true, start)! == 3
			continue
		}
		scheduled++
		retry := field(task, 'retry').as_map()
		assert field(retry, 'from').i64() == start && field(retry, 'at').i64() == deadline
		assert deadline - start == field(item, 'delayMs').i64()
		assert claim_decision(task, false, deadline)! == 0
		assert claim_decision(task, true, deadline - 1)! == 0
		assert claim_decision(task, true, deadline)! == 1
		assert field(task, 'attempt').int() + 1 == field(item, 'nextAttempt').int()
	}
	assert scheduled == 32
}

fn delayed_request(id string, revision int) !map[string]json2.Any {
	return {
		'action': json2.Any('generate')
		'id': json2.Any(id)
		'requestId': json2.Any(rand.uuid_v4())
		'revision': json2.Any(revision)
		'provider': json2.Any('local')
		'prompt': json2.Any('Confirm receipt.')
		'contextDigest': json2.Any(sha('context'))
		'policyDigest': json2.Any(sha('policy'))
		'retryPolicy': field(retry_cases()!, 'defaults')
	}
}

fn retry_room(root string, actor string) !string {
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id': json2.Any(id)
		'requestId': json2.Any(rand.uuid_v4())
		'revision': json2.Any(0)
		'action': json2.Any('create')
		'title': json2.Any('Retry')
	})!
	return id
}

fn test_interruption_waits_after_restart_and_fences_each_attempt() ! {
	root := os.join_path(os.temp_dir(), 'retry-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	a := 'mapper@' + sha('a')
	id := retry_room(root, a)!
	request := delayed_request(id, 1)!
	ack := generate(root, 'shop', a, request)!
	job := str_field(ack.as_map(), 'taskId')
	mut now := time.now().unix_milli()
	for attempt in 1 .. 5 {
		first := checkpoint(root, 'shop', a, id, job, .claim, '', {}, false, now)!.as_map()
		assert field(first, 'attempt').int() == attempt && 'retry' !in first
		lease := str_field(first, 'lease')
		expiry := field(first, 'leaseUntil').i64()
		assert lease != '' && expiry == now + 90000
		checkpoint(root, 'shop', a, id, job, .preview, lease, {
			'model': json2.Any('local')
			'text': json2.Any('Draft ' + attempt.str())
		}, false, now + 1)!
		if _ := checkpoint(root, 'shop', a, id, job, .claim, '', {}, false, expiry - 1) { assert false }
		// Expiration alone cannot grant a fresh lease. Opening the database
		// again must reveal the same retry without a private token.
		lost := checkpoint(root, 'shop', a, id, job, .claim, '', {}, false, expiry)!.as_map()
		assert 'lease' !in lost && 'preview' !in lost && field(lost, 'attempt').int() == attempt
		assert encode(task_info(root, 'shop', id, job)!) == encode(json2.Any(lost))
		assert pending_for(root, 'shop', a, 1, ['local'])!.len == 0
		if _ := checkpoint(root, 'shop', a, id, job, .fail, lease, {}, true, expiry) { assert false }
		if attempt == 4 {
			assert str_field(lost, 'status') == 'failed' && str_field(lost, 'reason') == 'interrupted'
			assert 'retry' !in lost
			assert str_field(claim(root, 'shop', a, id, job)!.as_map(), 'status') == 'failed'
			break
		}
		now = expiry + [2000,4000,8000][attempt - 1]
		assert str_field(lost, 'status') == 'pending'
		assert field(field(lost, 'retry').as_map(), 'at').i64() == now
		if _ := checkpoint(root, 'shop', a, id, job, .claim, '', {}, false, now - 1) { assert false }
		assert generate(root, 'shop', a, request)! == ack
	}
	room := read(root, 'shop', id)!.as_map()
	assert field(room, 'activeTasks').int() == 0 && field(room, 'messageCount').int() == 1
	rows := field(room, 'entries').as_array()
	assert rows.filter('interrupted' in it.as_map()).len == 4
	assert rows.filter('retry' in it.as_map()).len == 3
	assert rows.filter(str_field(it.as_map(), 'action') == 'claim').len == 4
	assert !encode(read_context(root, 'shop', id, 32768)!).contains('Draft')
	assert field(usage(root, 'shop', sha('a'))!.as_map(), 'responses').int() == 0
}

fn test_delayed_task_does_not_starve_ready_tasks_and_is_cancellable() ! {
	root := os.join_path(os.temp_dir(), 'pending-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	a := 'mapper@' + sha('a')
	id := retry_room(root, a)!
	mut args := delayed_request(id, 1)!
	mut policy := field(args, 'retryPolicy').as_map().clone()
	policy['baseDelayMs'] = 60000
	args['retryPolicy'] = policy
	old := str_field(generate(root, 'shop', a, args)!.as_map(), 'taskId')
	lease := str_field(claim(root, 'shop', a, id, old)!.as_map(), 'lease')
	model_failed(root, 'shop', a, id, old, lease, ModelFailure{http_status: 429})!
	if _ := claim(root, 'shop', a, id, old) { assert false }
	newer := str_field(generate(root, 'shop', a, delayed_request(id, 4)!)!.as_map(), 'taskId')
	ready := pending_for(root, 'shop', a, 1, ['local'])!
	assert ready.len == 1 && str_field(ready.first().as_map(), 'taskId') == newer
	assert pending_in_room(root, 'shop', a, id, 1, ['local'])! == ready
	cancel := {
		'id':json2.Any(id)
		'requestId':json2.Any(rand.uuid_v4())
		'action':json2.Any('abort')
		'revision':json2.Any(5)
		'taskId':json2.Any(old)
	}
	result := abort(root, 'shop', a, cancel)!
	assert abort(root, 'shop', a, cancel)! == result
	task := task_info(root, 'shop', id, old)!.as_map()
	assert str_field(task, 'status') == 'aborted' && 'retry' !in task
	second := str_field(claim(root, 'shop', a, id, newer)!.as_map(), 'lease')
	model_failed(root, 'shop', a, id, newer, second, ModelFailure{http_status: 403})!
	assert str_field(task_info(root, 'shop', id, newer)!.as_map(), 'reason') == 'model_error'
	assert pending(root, 'shop', a, 100)!.len == 0
	assert !encode(read(root, 'shop', id)!).contains('httpStatus')
}

fn test_invalid_retry_state_cannot_wake_or_extend_a_task() ! {
	base := field(retry_cases()!, 'defaults')
	mut task := {
		'kind': json2.Any('generation')
		'status': json2.Any('pending')
		'attempt': json2.Any(1)
		'leaseUntil': 0
		'retryPolicy': base
	}
	if _ := claim_decision(task, true, 9999) { assert false }
	for bad in ['null','{}','{"from":1,"at":1,"reason":"interrupted"}',
		'{"from":1,"at":2001,"reason":"fake"}','{"from":1,"at":2001,"reason":"transient","extra":1}',
		'{"from":"1","at":2001,"reason":"interrupted"}','{"from":1,"at":2001.2,"reason":"transient"}'] {
		task['retry'] = parse_json(bad)!
		if _ := claim_decision(task, true, 9999) { assert false, bad }
	}
	for key in ['enabled','baseDelayMs','maxAgentDelayMs','maxRetries'] {
		mut policy := base.as_map().clone()
		policy.delete(key)
		task['retryPolicy'] = policy
		if _ := claim_decision(task, true, 9999) { assert false }
	}
	assert contracts.retry_deadline(9007199254740991, 1) == 0
	assert contracts.retry_deadline(0, 1) == 0
	assert contracts.retry_delay(128, 600000, 600000) == 600000
	assert contracts.retry_delay(129, 600000, 600000) == 0
}

fn test_malformed_persisted_leases_cannot_settle_recover_or_enter_discovery() ! {
	root := os.join_path(os.temp_dir(), 'lease-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('lease')
	id := retry_room(root, actor)!
	ack := generate(root, 'shop', actor, delayed_request(id, 1)!)!
	job := str_field(ack.as_map(), 'taskId')
	key := 'task-' + job
	claim(root, 'shop', actor, id, job)!
	active := stored_task(chord.read(root, 'shop', id)!, job)!
	lease := str_field(active, 'lease')
	until := field(active, 'leaseUntil').i64()
	assert check_task_lease(active, actor, lease, until - 1)! == until
	if _ := check_task_lease(active, actor, lease, until) { assert false }
	assert claim_decision(active, true, until)! == 2
	assert claim_decision(active, false, until)! == 0
	for raw in ['{"leaseUntil":null}', '{"leaseUntil":false}', '{"leaseUntil":"1"}',
		'{"leaseUntil":1.5}', '{"leaseUntil":-1}', '{"leaseUntil":0}', '{"leaseUntil":9007199254740992}',
		'{"lease":"invalid"}', '{"attempt":0}', 'leaseUntil', 'lease'] {
		mut damaged := map[string]json2.Any{}
		for k, v in active {
			if k != raw { damaged[k] = v }
		}
		patch := if raw.starts_with('{') { raw } else { '{}' }
		for k, v in parse_json(patch)!.as_map() { damaged[k] = v }
		snapshot := chord.read(root, 'shop', id)!
		mut summary := checked_summary(snapshot, 'shop')!
		summary['revision'] = snapshot.revision + 1
		chord.commit(root, 'shop', id, snapshot.revision, rand.uuid_v4(), sha(raw), {
			'summary': json2.Any(summary)
			key:       json2.Any(damaged)
		}, [])!
		if _ := pending_for(root, 'shop', actor, 1, ['local']) { assert false, raw }
		if _ := room_task_graph(root, 'shop', id) { assert false, raw }
		if _ := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, until) { assert false, raw }
		if _ := checkpoint(root, 'shop', actor, id, job, .fail, lease, {}, false, until - 1) { assert false, raw }
		assert chord.read(root, 'shop', id)!.revision == snapshot.revision + 1
	}
}

fn test_lease_writes_fit_the_portable_clock_and_resume_keeps_the_budget() ! {
	last := i64(9007199254740991)
	for generation in [false, true] {
		start := last - contracts.durable_lease(generation)
		assert lease_deadline(start, generation)! == last
		for now in [i64(-1), 0, start + 1, max_i64] {
			if _ := lease_deadline(now, generation) { assert false }
		}
	}
	mut task := {
		'kind':                  json2.Any('generation')
		'status':                'pending'
		'leaseUntil':            0
		'attempt':               3
		'resumePending':         true
		'resumeRequestId':       rand.uuid_v4()
		'overflowInputRevision': 2
		'inputRevision':         5
	}
	assert claim_decision(task, true, 100)! == 1
	assert claim_decision(task, false, 100)! == 0
	for change in ['{"attempt":0}', '{"attempt":4}', '{"kind":""}', '{"leaseUntil":100}',
		'{"retry":{}}', '{"overflowInputRevision":0}', '{"overflowInputRevision":5}'] {
		mut invalid := task.clone()
		for key, value in parse_json(change)!.as_map() { invalid[key] = value }
		if _ := claim_decision(invalid, true, 100) { assert false, change }
	}
	start_attempt(mut task, 3, 100)!
	assert field(task, 'attempt').int() == 3 && 'resumePending' !in task
}

fn test_lease_expiring_inside_the_writer_rolls_back_claim_reply_and_meter() ! {
	root := os.join_path(os.temp_dir(), 'lease-commit-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('commit')
	id := retry_room(root, actor)!
	ack := generate(root, 'shop', actor, delayed_request(id, 1)!)!
	job := str_field(ack.as_map(), 'taskId')
	mut times := [i64(91000), 1000]
	late_claim := fn [mut times] () i64 { return times.pop() }
	if _ := checkpoint_at(root, 'shop', actor, id, job, .claim, '', {}, false, late_claim) {
		assert false
	} else {
		assert err.msg() == 'Vroom task lease lost'
	}
	assert chord.read(root, 'shop', id)!.revision == 2
	active := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, 1000)!.as_map()
	lease := str_field(active, 'lease')
	reply := {
		'model':        json2.Any('local')
		'text':         'Only once.'
		'inputTokens':  6
		'outputTokens': 3
	}
	mut ticks := [i64(91000), 90999]
	late_reply := fn [mut ticks] () i64 { return ticks.pop() }
	if _ := checkpoint_at(root, 'shop', actor, id, job, .respond, lease, reply, false, late_reply) {
		assert false
	} else {
		assert err.msg() == 'Vroom task lease lost'
	}
	mut failed_ticks := [i64(91000), 90999]
	late_failure := fn [mut failed_ticks] () i64 { return failed_ticks.pop() }
	signal := {
		'attemptUsage': json2.Any(failure_usage(ModelFailure{
			http_status: 503
			usage:       AttemptUsage{'local', 17, 2}
		})!)
	}
	if _ := checkpoint_at(root, 'shop', actor, id, job, .provider_error, lease, signal, true, late_failure) {
		assert false
	} else {
		assert err.msg() == 'Vroom task lease lost'
	}
	assert 'failedUsage' !in usage_report(root, 'shop', sha('commit'))!
	snapshot := chord.read(root, 'shop', id)!
	assert snapshot.revision == 3 && str_field(stored_task(snapshot, job)!, 'lease') == lease
	assert field(usage(root, 'shop', sha('commit'))!.as_map(), 'responses').int() == 0
	assert !encode(read(root, 'shop', id)!).contains('Only once.')
	lost := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, 91000)!.as_map()
	assert str_field(lost, 'status') == 'pending' && 'retry' in lost && 'lease' !in lost
}

fn test_provider_limit_fences_a_retry_even_after_a_transient_response() ! {
	root := os.join_path(os.temp_dir(), 'limit-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('a')
	id := retry_room(root, actor)!
	receipt := generate(root, 'shop', actor, delayed_request(id, 1)!)!
	job := str_field(receipt.as_map(), 'taskId')
	first := str_field(claim(root, 'shop', actor, id, job)!.as_map(), 'lease')
	transient := ModelFailure{http_status: 429}
	limited := ModelFailure{http_status: 429, provider_limit: true}
	scheduled := model_failed(root, 'shop', actor, id, job, first, transient)!.as_map()
	deadline := field(field(scheduled, 'retry').as_map(), 'at').i64()
	assert deadline > 0 && str_field(scheduled, 'status') == 'pending'
	next := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, deadline)!.as_map()
	lease := str_field(next, 'lease')
	assert lease != '' && lease != first && 'retry' !in next
	if _ := model_failed(root, 'shop', actor, id, job, first, limited) { assert false }
	ambiguous := ModelFailure{interrupted: true, provider_limit: true}
	if _ := model_failed(root, 'shop', actor, id, job, lease, ambiguous) { assert false }
	terminal := model_failed(root, 'shop', actor, id, job, lease, limited)!
	task := terminal.as_map()
	assert str_field(task, 'status') == 'failed' && str_field(task, 'reason') == 'model_error'
	assert field(task, 'attempt').int() == 2 && 'retry' !in task && 'lease' !in task
	assert pending(root, 'shop', actor, 10)!.len == 0
	// The database decodes integer widths independently of the submitting process.
	assert encode(claim(root, 'shop', actor, id, job)!) == encode(terminal)
	if _ := model_failed(root, 'shop', actor, id, job, lease, transient) { assert false }
	history := encode(read(root, 'shop', id)!)
	assert !history.contains('httpStatus') && !history.contains('providerLimit')
}

fn test_provider_delay_survives_reload_and_does_not_repeat_on_a_new_attempt() ! {
	root := os.join_path(os.temp_dir(), 'delay-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('delay')
	id := retry_room(root, actor)!
	ack := generate(root, 'shop', actor, delayed_request(id, 1)!)!
	job := str_field(ack.as_map(), 'taskId')
	active := claim(root, 'shop', actor, id, job)!.as_map()
	lease := str_field(active, 'lease')
	for invalid in [ModelFailure{http_status:429, retry_after_ms:60001},
		ModelFailure{http_status:403, retry_after_ms:100},
		ModelFailure{interrupted:true, retry_after_ms:1},
		ModelFailure{http_status:429, provider_limit:true, retry_after_ms:1}] {
		if _ := model_failed(root, 'shop', actor, id, job, lease, invalid) { assert false }
	}
	waiting := model_failed(root, 'shop', actor, id, job, lease,
		ModelFailure{http_status:503, retry_after_ms:55000})!.as_map()
	assert encode(task_info(root, 'shop', id, job)!) == encode(json2.Any(waiting))
	retry := field(waiting, 'retry').as_map()
	due := field(retry, 'at').i64()
	assert due - field(retry, 'from').i64() == 55000
	assert field(retry, 'retryAfterMs').int() == 55000
	assert 'httpStatus' !in retry && 'lease' !in waiting
	assert pending_for(root, 'shop', actor, 1, ['local'])!.len == 0
	if _ := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, due - 1) { assert false }
	resumed := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, due)!.as_map()
	assert 'retry' !in resumed && field(resumed, 'attempt').int() == 2
	next := checkpoint(root, 'shop', actor, id, job, .provider_error, str_field(resumed, 'lease'),
		{}, true, due + 1)!.as_map()
	again := field(next, 'retry').as_map()
	assert 'retryAfterMs' !in again && field(again, 'at').i64() == due + 4001
}

fn test_saved_retry_hint_requires_consistency_and_an_approved_policy() ! {
	base := field(retry_cases()!, 'defaults')
	mut task := {
		'kind': json2.Any('generation')
		'status': json2.Any('pending')
		'attempt': json2.Any(1)
		'leaseUntil': json2.Any(0)
		'retryPolicy': base
	}
	for bad in ['null','true','{}','[]','"3000"','-1','0','1999','2000','3000.5',
		'60001','4294970296','3000,"other":1'] {
		task['retry'] = parse_json('{"from":1,"at":3001,"reason":"transient","retryAfterMs":' + bad + '}')!
		if _ := claim_decision(task, true, 80000) { assert false, bad }
	}
	for bad in ['{"from":1,"at":3001,"reason":"interrupted","retryAfterMs":3000}',
		'{"from":1,"at":2001,"reason":"transient","retryAfterMs":3000}',
		'{"from":1,"at":2001,"reason":"transient","retryAfterMs":2000}',
		'{"from":1,"at":60002,"reason":"transient","retryAfterMs":60001}'] {
		task['retry'] = parse_json(bad)!
		if _ := claim_decision(task, true, 80000) { assert false, bad }
	}
	assert contracts.provider_wait(2000, 5000, 5001) == 0
	assert contracts.provider_wait(2000, 5000, -1) == 0
	assert contracts.retry_checkpoint_delay(2000, 5000, 2500, false, true) == 0
	root := os.join_path(os.temp_dir(), 'unapproved-delay-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('legacy')
	id := retry_room(root, actor)!
	mut request := delayed_request(id, 1)!
	request.delete('retryPolicy')
	ack := generate(root, 'shop', actor, request)!
	job := str_field(ack.as_map(), 'taskId')
	lease := str_field(claim(root, 'shop', actor, id, job)!.as_map(), 'lease')
	fail := model_failed(root, 'shop', actor, id, job, lease,
		ModelFailure{http_status:429, retry_after_ms:3000})!.as_map()
	assert str_field(fail, 'status') == 'failed' && 'retry' !in fail
}

fn test_failed_attempts_match_pi_across_reopen_retry_and_replay() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-attempts.json').to_string()
	traces := field(parse_json(raw)!.as_map(), 'traces').as_array()
	assert traces.len == 4
	for sample in traces {
		root := os.join_path(os.temp_dir(), 'attempt-' + rand.uuid_v4())
		defer { os.rmdir_all(root) or {} }
		user := sha('reviewer')
		actor := 'mapper@' + user
		id := retry_room(root, actor)!
		trace := sample.as_map()
		entries := field(trace, 'entries').as_array()
		first := entries[0].as_map()
		mut last := entries[1].as_map().clone()
		last['text'] = 'Confirmed.'
		mut request := delayed_request(id, 1)!
		if field(first, 'model') == field(last, 'model') { request['modelId'] = field(first, 'model') }
		ack := generate(root, 'shop', actor, request)!
		job := str_field(ack.as_map(), 'taskId')
		running := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, 0)!.as_map()
		lease := str_field(running, 'lease')
		observation := AttemptUsage{
			model:         str_field(first, 'model')
			input_tokens:  field(first, 'inputTokens').i64()
			output_tokens: field(first, 'outputTokens').i64()
		}
		failure := ModelFailure{http_status: 503, usage: observation}
		hooks := GenerationHooks{}
		if _ := model_failed(root, 'shop', actor, id, job, rand.uuid_v4(), failure, hooks) { assert false }
		if _ := model_failed(root, 'shop', 'mapper@' + sha('other'), id, job, lease, failure, hooks) { assert false }
		for bad in [ModelFailure{usage: observation},
			ModelFailure{http_status: 429, usage: AttemptUsage{'other', -1, 0}},
			ModelFailure{http_status: 429, usage: AttemptUsage{'other', 0, 10000001}}] {
			if _ := model_failed(root, 'shop', actor, id, job, lease, bad, hooks) { assert false }
		}
		if 'modelId' in request {
			wrong := ModelFailure{http_status: 503, usage: AttemptUsage{'unexpected', 3, 4}}
			if _ := model_failed(root, 'shop', actor, id, job, lease, wrong, hooks) { assert false }
		}
		assert 'failedUsage' !in usage_report(root, 'shop', user)!
		pending := model_failed(root, 'shop', actor, id, job, lease, failure, hooks)!.as_map()
		assert str_field(pending, 'status') == 'pending' && 'attemptUsage' !in pending
		assert !encode(read(root, 'shop', id)!).contains('inputTokens')
		assert !encode(read(root, 'shop', id)!).contains('httpStatus')
		waiting := usage_report(root, 'shop', user)!
		assert field(field(waiting, 'usage').as_map(), 'responses').i64() == 0
		failed := field(waiting, 'failedUsage').as_map()
		assert field(failed, 'attempts').i64() == 1
		assert field(failed, 'inputTokens').i64() == observation.input_tokens
		assert field(failed, 'outputTokens').i64() == observation.output_tokens
		assert field(waiting, 'reportedUsage') == field(waiting, 'failedUsage')
		assert 'failedUsage' !in usage_report(root, 'shop', sha('other'))!
		assert 'failedUsage' !in usage_report(root, 'another', user)!
		if _ := model_failed(root, 'shop', actor, id, job, lease, failure, hooks) { assert false }
		due := field(field(pending, 'retry').as_map(), 'at').i64()
		second := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, due)!.as_map()
		assert field(second, 'attempt').int() == 2
		if _ := model_failed(root, 'shop', actor, id, job, lease, failure, hooks) { assert false }
		next := str_field(second, 'lease')
		respond(root, 'shop', actor, id, job, next, last)!
		if _ := respond(root, 'shop', actor, id, job, next, last) { assert false }
		if _ := model_failed(root, 'shop', actor, id, job, next, failure, hooks) { assert false }
		assert generate(root, 'shop', actor, request)! == ack
		report := usage_report(root, 'shop', user)!
		assert field(report, 'failedUsage') == field(waiting, 'failedUsage')
		assert field(field(report, 'usage').as_map(), 'responses').i64() == 1
		combined := field(report, 'reportedUsage').as_map()
		assert field(combined, 'attempts').i64() == 2
		assert field(combined, 'inputTokens').i64() == observation.input_tokens + 103
		assert field(combined, 'outputTokens').i64() == observation.output_tokens + 17
		assert parse_json(encode(field(combined, 'models')))!.as_array() == field(trace, 'models').as_array()
	}
}

fn test_reported_usage_preserves_terminal_vetoes_and_interruption_policy() ! {
	root := os.join_path(os.temp_dir(), 'terminal-usage-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('terminal')
	actor := 'mapper@' + user
	counts := AttemptUsage{'local', 10, 3}
	for i, failure in [
		ModelFailure{http_status: 429, provider_limit: true, usage: counts},
		ModelFailure{http_status: 400, provider_limit: true, context_overflow: true, usage: counts},
		ModelFailure{http_status: 403, usage: counts},
		ModelFailure{interrupted: true, usage: counts},
	] {
		id := retry_room(root, actor)!
		ack := generate(root, 'shop', actor, delayed_request(id, 1)!)!
		job := str_field(ack.as_map(), 'taskId')
		lease := str_field(claim(root, 'shop', actor, id, job)!.as_map(), 'lease')
		if failure.interrupted {
			preview(root, 'shop', actor, id, job, lease, 'local', 'Work in progress')!
			if _ := model_failed(root, 'shop', actor, id, job, lease, ModelFailure{
				interrupted: true
				usage: AttemptUsage{'wrong', 1, 1}
			}) { assert false }
		}
		result := model_failed(root, 'shop', actor, id, job, lease, failure)!.as_map()
		assert ('retry' in result) == failure.interrupted
		assert (str_field(result, 'status') == 'failed') == !failure.interrupted
		assert (str_field(result, 'reason') == 'context_overflow') == failure.context_overflow
		report := usage_report(root, 'shop', user)!
		assert field(field(report, 'usage').as_map(), 'responses').int() == 0
		assert field(field(report, 'failedUsage').as_map(), 'attempts').int() == i + 1
		assert field(field(report, 'reportedUsage').as_map(), 'inputTokens').int() == 10 * (i + 1)
	}
}
