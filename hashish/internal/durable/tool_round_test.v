module durable

import hashish.internal.model { digest, encode, field, sha, str_field }
import json2
import os
import rand
import time

fn create_read_room(root string, actor string, job string) !string {
	return create_read_room_limit(root, actor, job, 1)!
}

fn create_read_room_limit(root string, actor string, job string, limit int) !string {
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  0
		'action':    'create'
		'title':     'Read inventory'
	})!
	mut args := {
		'action':         json2.Any('generate')
		'id':             id
		'requestId':      job
		'revision':       1
		'provider':       'local'
		'modelId':        'demo'
		'prompt':         'Find directions.'
		'includeTools':   true
		'allowToolCalls': true
		'contextDigest':  sha('context')
		'policyDigest':   sha('policy')
	}
	if limit > 1 { args['toolCallLimit'] = limit }
	generate(root, 'shop', actor, args)!
	return id
}

fn read_call() map[string]json2.Any {
	return {
		'name':         json2.Any('locate')
		'model':        'demo'
		'id':           'private_provider_id'
		'arguments':    '{"query":"vehicle-marker","limit":1}'
		'inputTokens':  14
		'outputTokens': 2
	}
}

fn read_answer() map[string]json2.Any {
	return {
		'model':        json2.Any('demo')
		'text':         'Ready.'
		'inputTokens':  18
		'outputTokens': 4
	}
}

fn test_catalog_read_recovers_both_cuts_without_repeat_charge_or_public_intent() ! {
	root := os.join_path(os.temp_dir(), 'calls-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('mapper')
	actor := 'mapper@' + user
	job := rand.uuid_v4()
	id := create_read_room(root, actor, job)!
	first := claim(root, 'shop', actor, id, job)!.as_map()
	lease := str_field(first, 'lease')
	key := str_field(first, 'toolRequestId')
	assert key != '' && key != job
	if _ := tool_result(root, 'shop', actor, id, job, lease, sha('x')) {
		assert false
	}
	if _ := preview(root, 'shop', actor, id, job, lease, 'demo', 'Ready') {
		assert false
	}
	for key2, bad in {
		'id':           json2.Any('bad id')
		'model':        'other'
		'inputTokens':  -1
		'outputTokens': 10000001
		'arguments':    '{"query":"safe","query":"other"}'
		'extra':        1
	} {
		mut invalid := read_call()
		invalid[key2] = bad
		if _ := tool_intent(root, 'shop', actor, id, job, lease, invalid) {
			assert false
		}
	}
	assert field(usage(root, 'shop', user)!.as_map(), 'responses').int() == 0
	saved := tool_intent(root, 'shop', actor, id, job, lease, read_call())!.as_map()
	intent := field(saved, 'toolIntent').as_map()
	next := str_field(intent, 'requestId')
	assert next != '' && next != key && next != job
	assert str_field(intent, 'replay') == 'safe'
	if _ := tool_intent(root, 'shop', actor, id, job, lease, read_call()) {
		assert false
	}
	if _ := respond(root, 'shop', actor, id, job, lease, read_answer()) {
		assert false
	}
	// Simulate a process loss directly after saving the proposal.
	expiry := field(saved, 'leaseUntil').i64()
	middle := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, expiry)!.as_map()
	owner := str_field(middle, 'lease')
	assert lease != owner && digest(field(middle, 'toolIntent')) == digest(intent)
	if _ := tool_result(root, 'shop', actor, id, job, lease, sha('out')) {
		assert false
	}
	if _ := tool_result(root, 'shop', 'other@' + user, id, job, owner, sha('out')) {
		assert false
	}
	if _ := tool_result(root, 'shop', actor, id, job, owner, 'bad') {
		assert false
	}
	checkpoint(root, 'shop', actor, id, job, .tool_result, owner, {
		'digest': json2.Any(sha('out'))
	}, false, expiry + 1)!
	if _ := tool_result(root, 'shop', actor, id, job, owner, sha('out')) {
		assert false
	}
	// Simulate a second loss immediately before the final provider request.
	last := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, expiry + 90001)!.as_map()
	assert str_field(last, 'toolRequestId') == key && field(last, 'attempt').int() == 3
	assert str_field(last, 'toolOutputDigest') == sha('out')
	assert str_field(field(last, 'toolIntent').as_map(), 'requestId') == next
	for view in [task_info(root, 'shop', id, job)!, read(root, 'shop', id)!] {
		for private_value in [key, next, 'private_provider_id', 'vehicle-marker', 'locate', sha('out')] {
			assert !encode(view).contains(private_value)
		}
	}
	if _ := respond(root, 'shop', actor, id, job, owner, read_answer()) {
		assert false
	}
	result := respond(root, 'shop', actor, id, job, str_field(last, 'lease'), read_answer())!
	assert 'toolIntent' !in result.as_map() && 'toolOutputDigest' !in result.as_map()
	assert digest(claim(root, 'shop', actor, id, job)!) == digest(result)
	meter := usage(root, 'shop', user)!.as_map()
	assert field(meter, 'responses').int() == 2 && field(meter, 'inputTokens').int() == 32
	assert field(meter, 'outputTokens').int() == 6
	assert field(read(root, 'shop', id)!.as_map(), 'messageCount').int() == 2
}

fn test_abort_fences_catalog_continuation_without_erasing_metered_response() ! {
	root := os.join_path(os.temp_dir(), 'abort-call-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('mapper')
	actor := 'mapper@' + user
	for revision in [4, 5] {
		job := rand.uuid_v4()
		id := create_read_room(root, actor, job)!
		start := claim(root, 'shop', actor, id, job)!.as_map()
		lease := str_field(start, 'lease')
		tool_intent(root, 'shop', actor, id, job, lease, read_call())!
		if revision == 5 { tool_result(root, 'shop', actor, id, job, lease, sha('out'))! }
		abort(root, 'shop', actor, {
			'id':        json2.Any(id)
			'action':    'abort'
			'revision':  revision
			'requestId': rand.uuid_v4()
			'taskId':    job
		})!
		if _ := check_generation_lease(root, 'shop', actor, id, job, lease) {
			assert false
		}
		if _ := tool_result(root, 'shop', actor, id, job, lease, sha('out')) {
			assert false
		}
		if _ := respond(root, 'shop', actor, id, job, lease, read_answer()) {
			assert false
		}
		assert str_field(task_info(root, 'shop', id, job)!.as_map(), 'status') == 'aborted'
	}
	assert field(usage(root, 'shop', user)!.as_map(), 'responses').int() == 2
}

fn test_read_checkpoint_timing() ! {
	if os.getenv('HASHISH_TOOL_ROUND_BENCH') != '1' { return }
	mut single := time_read_sequence(1)!
	single['loop'] = time_read_sequence(4)!
	println(json2.encode(single))
}

fn time_read_sequence(limit int) !map[string]json2.Any {
	root := os.join_path(os.temp_dir(), 'reads-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('mapper')
	warmup, samples := 10, 100
	mut ns := []i64{cap: samples}
	mut calls := []map[string]json2.Any{}
	mut hashes := []string{}
	for index in 0 .. limit {
		mut call := read_call()
		call['id'] = 'read_' + index.str()
		calls << call
		hashes << sha('out-' + index.str())
	}
	for i in 0 .. warmup + samples {
		job := rand.uuid_v4()
		id := create_read_room_limit(root, actor, job, limit)!
		lease := str_field(claim(root, 'shop', actor, id, job)!.as_map(), 'lease')
		timer := time.new_stopwatch()
		for index, call in calls {
			proposal := if index == 0 {
				tool_intent(root, 'shop', actor, id, job, lease, call)!
			} else {
				next_tool_intent(root, 'shop', actor, id, job, lease, call, hashes[index - 1])!
			}
			if limit == 1 {
				tool_result(root, 'shop', actor, id, job, lease, hashes[index])!
			} else {
				key := str_field(field(proposal.as_map(), 'toolIntent').as_map(), 'requestId')
				next_tool_result(root, 'shop', actor, id, job, lease, hashes[index], key)!
			}
		}
		elapsed := timer.elapsed().nanoseconds()
		respond(root, 'shop', actor, id, job, lease, read_answer())!
		if i >= warmup { ns << elapsed }
	}
	assert ns.len == samples && ns.all(it > 0)
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'commits': json2.Any(2 * limit)
		'warmup':  warmup
		'samples': samples
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
	}
}

fn test_catalog_checkpoints_reject_inconsistent_history_before_recovery() ! {
	root := os.join_path(os.temp_dir(), 'read-history-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('mapper')
	job := rand.uuid_v4()
	id := create_read_room_limit(root, actor, job, 3)!
	start := claim(root, 'shop', actor, id, job)!.as_map()
	lease := str_field(start, 'lease')
	first := tool_intent(root, 'shop', actor, id, job, lease, read_call())!.as_map()
	key := str_field(field(first, 'toolIntent').as_map(), 'requestId')
	hash := sha('first')
	until := next_tool_result(root, 'shop', actor, id, job, lease, hash, key)!
	mut second := read_call()
	second['id'] = 'private_call_2'
	saved := next_tool_intent(root, 'shop', actor, id, job, lease, second, hash)!.as_map()
	assert field(saved, 'leaseUntil').i64() == until
	check_tool_state(saved)!
	for key2, bad in {
		'toolHistory':   json2.Any([]json2.Any{})
		'toolCallLimit': 1
		'toolRequestId': key
		'toolIntent':    field(first, 'toolIntent')
	} {
		mut invalid := map[string]json2.Any{}
		for k, v in saved { invalid[k] = v }
		invalid[key2] = bad
		if _ := check_tool_state(invalid) { assert false, key2 }
	}
	for bad in [json2.Any(json2.null), json2.Any([json2.Any('hidden')]), field(first, 'toolIntent')] {
		mut invalid := map[string]json2.Any{}
		for k, v in saved { invalid[k] = v }
		invalid['toolHistory'] = bad
		if _ := check_tool_state(invalid) { assert false }
	}
	if _ := next_tool_result(root, 'shop', actor, id, job, lease, sha('late'), key) { assert false }
	if _ := respond(root, 'shop', actor, id, job, lease, read_answer()) { assert false }
}
