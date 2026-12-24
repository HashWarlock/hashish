module durable

import hashish.internal.model { digest, encode, field, sha, str_field }
import json2
import os
import rand
import time

fn create_read_room(root string, actor string, job string) !string {
	id := rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  0
		'action':    'create'
		'title':     'Read inventory'
	})!
	generate(root, 'shop', actor, {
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
	})!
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
	root := os.join_path(os.temp_dir(), 'reads-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	actor := 'mapper@' + sha('mapper')
	warmup, samples := 10, 100
	mut ns := []i64{cap: samples}
	call := read_call()
	hash := sha('out')
	for i in 0 .. warmup + samples {
		job := rand.uuid_v4()
		id := create_read_room(root, actor, job)!
		lease := str_field(claim(root, 'shop', actor, id, job)!.as_map(), 'lease')
		timer := time.new_stopwatch()
		tool_intent(root, 'shop', actor, id, job, lease, call)!
		tool_result(root, 'shop', actor, id, job, lease, hash)!
		elapsed := timer.elapsed().nanoseconds()
		respond(root, 'shop', actor, id, job, lease, read_answer())!
		if i >= warmup { ns << elapsed }
	}
	assert ns.len == samples && ns.all(it > 0)
	mut sorted := ns.clone()
	sorted.sort()
	println(json2.encode({
		'commits': json2.Any(2)
		'warmup':  warmup
		'samples': samples
		'ns':      json2.Any(ns.map(json2.Any(it)))
		'p50Ns':   sorted[49]
		'p95Ns':   sorted[94]
		'p99Ns':   sorted[98]
	}))
}
