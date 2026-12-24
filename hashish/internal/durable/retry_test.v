module durable

import hashish.internal.contracts
import hashish.internal.model { ModelFailure, encode, field, parse_json, sha, str_field }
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
			'retryPolicy': field(item, 'policy')
		}
		interrupted := str_field(item, 'kind') == 'interrupted'
		retryable := interrupted || contracts.retry_http(field(item, 'status').int(), false)
		start := field(item, 'from').i64()
		deadline := field(item, 'until').i64()
		schedule_generation(mut task, start, retryable, interrupted)!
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
