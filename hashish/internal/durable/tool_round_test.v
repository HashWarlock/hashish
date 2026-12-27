module durable

import hashish.internal.model { ToolPrefix, argument_snapshot, parse_json, digest, encode, field, sha, str_field }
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
	single['arguments'] = time_argument_stream()!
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
	mut batch := read_timings(ns, warmup, samples)
	batch['commits'] = 2 * limit
	return batch
}

fn time_argument_stream() !map[string]json2.Any {
	raw := argument_cases()!.argument_cases[0].raw
	assert raw.len == 278
	warmup, samples := 10, 100
	mut ns := []i64{cap: samples}
	for iteration in 0 .. warmup + samples {
		mut prefix := ToolPrefix{}
		mut snapshots := 0
		mut finished := false
		timer := time.new_stopwatch()
		for i in 0 .. raw.len {
			prefix = prefix.extend('c1', 'write', 'demo', i, raw[i..i + 1], true)!
			if prefix.frames % 16 == 0 || prefix.frames == raw.len {
				_, finished = argument_snapshot(prefix.arguments)!
				snapshots++
			}
		}
		elapsed := timer.elapsed().nanoseconds()
		assert finished && snapshots == 18 && prefix.arguments == raw
		if iteration >= warmup { ns << elapsed }
	}
	mut batch := read_timings(ns, warmup, samples)
	batch['frames'] = raw.len
	batch['snapshots'] = 18
	return batch
}

fn read_timings(ns []i64, warmup int, samples int) map[string]json2.Any {
	assert ns.len == samples && ns.all(it > 0)
	mut sorted := ns.clone()
	sorted.sort()
	return {
		'warmup':  json2.Any(warmup)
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

fn test_model_discovery_reclaims_search_and_loaded_read_without_public_state_or_double_charge() ! {
	root := os.join_path(os.temp_dir(), 'discover-resume-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('mapper')
	actor := 'mapper@' + user
	id, job := rand.uuid_v4(), rand.uuid_v4()
	apply(root, 'shop', actor, {
		'id':        json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision':  0
		'action':    'create'
		'title':     'Check inventory'
	})!
	review := sha('eligible')
	args := {
		'action':           json2.Any('generate')
		'id':               id
		'requestId':        job
		'revision':         1
		'provider':         'local'
		'modelId':          'demo'
		'prompt':           'Which service?'
		'includeTools':     true
		'allowToolCalls':   true
		'toolCallLimit':    2
		'allowToolSearch':  true
		'toolSearchDigest': review
		'contextDigest':    sha('context')
		'policyDigest':     sha('policy')
	}
	for missing in ['includeTools', 'allowToolCalls', 'toolCallLimit', 'allowToolSearch', 'toolSearchDigest'] {
		mut invalid := args.clone()
		invalid.delete(missing)
		if _ := generate(root, 'shop', actor, invalid) { assert false, missing }
	}
	assert model.discovery_requested(args)!
	for flag in ['includeTools', 'allowToolCalls', 'allowToolSearch'] {
		for value in ['false', '1', '"true"', 'null'] {
			raw := encode(args).replace('"${flag}":true', '"${flag}":${value}')
			invalid := model.parse_json(raw)!.as_map()
			if _ := model.discovery_requested(invalid) { assert false, flag }
		}
	}
	receipt := generate(root, 'shop', actor, args)!
	mut changed := args.clone()
	changed['toolSearchDigest'] = sha('replacement')
	if _ := generate(root, 'shop', actor, changed) { assert false }
	start := claim(root, 'shop', actor, id, job)!.as_map()
	lease := str_field(start, 'lease')
	if _ := tool_intent(root, 'shop', actor, id, job, lease, read_call()) { assert false }
	mut search := read_call()
	search['name'] = 'tool_search'
	search['id'] = 'search_private'
	first := tool_intent(root, 'shop', actor, id, job, lease, search)!.as_map()
	resumed := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, field(first, 'leaseUntil').i64())!.as_map()
	assert digest(field(first, 'toolIntent')) == digest(field(resumed, 'toolIntent'))
	assert str_field(resumed, 'toolSearchDigest') == review
	second := str_field(resumed, 'lease')
	key := str_field(field(first, 'toolIntent').as_map(), 'requestId')
	next_tool_result(root, 'shop', actor, id, job, second, sha('match'), key)!
	saved := next_tool_intent(root, 'shop', actor, id, job, second, read_call(), sha('match'))!.as_map()
	key2 := str_field(field(saved, 'toolIntent').as_map(), 'requestId')
	expiry := next_tool_result(root, 'shop', actor, id, job, second, sha('result'), key2)!
	final := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false, expiry)!.as_map()
	assert digest(field(final, 'toolHistory')) == digest(field(saved, 'toolHistory'))
	assert str_field(final, 'toolOutputDigest') == sha('result')
	assert str_field(field(final, 'toolIntent').as_map(), 'requestId') == key2
	for marker in [review, 'allowToolSearch', 'toolSearchDigest', 'search_private', 'vehicle-marker', key, key2] {
		assert !encode(read(root, 'shop', id)!).contains(marker)
	}
	respond(root, 'shop', actor, id, job, str_field(final, 'lease'), read_answer())!
	assert generate(root, 'shop', actor, args)! == receipt
	assert field(usage(root, 'shop', user)!.as_map(), 'responses').int() == 3
	_, names := tool_names(root, 'shop', actor, id, 0)!
	assert names.len == 0
}

struct PrefixSchedule {
	width int
	every int
	cuts []int
}

struct ArgumentCase {
	raw string
	schedules []PrefixSchedule
	snapshots []string
}

struct PartialRecovery {
	prefix string
	id string
	name string
	arguments string
}

struct PartialFixture {
	revision string
	argument_cases []ArgumentCase @[json: 'argumentCases']
	recovery_cases []PartialRecovery @[json: 'recoveryCases']
}

fn argument_cases() !PartialFixture {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-partial-tools.json').to_string()
	return json2.decode[PartialFixture](raw, strict: true)!
}

fn test_pinned_private_argument_snapshots_and_final_calls() ! {
	fixture := argument_cases()!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.argument_cases.len == 3
	mut checked := 0
	for item in fixture.argument_cases {
		assert item.schedules.len == 18 && item.snapshots.len == item.raw.len
		for plan in item.schedules {
			mut prefix := ToolPrefix{}
			mut cut := 0
			for start := 0; start < item.raw.len; start += plan.width {
				end := int_min(start + plan.width, item.raw.len)
				prefix = prefix.extend('c1', 'write', 'demo', prefix.frames, item.raw[start..end], true)!
				if prefix.frames % plan.every != 0 && end < item.raw.len { continue }
				assert plan.cuts[cut] == end
				cut++
				args, finished := argument_snapshot(prefix.arguments)!
				assert finished == (end == item.raw.len)
				assert encode(args) == encode(parse_json(item.snapshots[end - 1])!), 'at byte ' + end.str()
				checked++
			}
			assert cut == plan.cuts.len
			mut call := read_call()
			call['id'] = 'c1'
			call['name'] = 'write'
			call['arguments'] = item.raw
			assert prefix.accepts(call)
			call['arguments'] = item.raw + ' '
			assert !prefix.accepts(call)
		}
	}
	assert checked > 1000
}

fn test_argument_prefix_rejects_bad_shapes_and_reused_frames() ! {
	for raw in ['', '[]', 'false', '{"x":}', '{"x":1,}', '{"x":1,"x":', r'{"a":0,"\u0061":0}',
		'{"q":trux', r'{"v":"\uq', '{} {}', '{"x":['.repeat(33), ' '.repeat(4097), '{"x":1e-}'] {
		if _, _ := argument_snapshot(raw) { assert false, raw }
	}
	p := ToolPrefix{}.extend('call', 'lookup', 'demo', 0, '{', true)!
	for index in [-1, 0, 2, 300] {
		if _ := p.extend('call', 'lookup', 'demo', index, '}', true) { assert false }
	}
	if _ := p.extend('call', 'lookup', 'demo', 1, '}', false) { assert false }
	if _ := p.extend('id', 'lookup', 'demo', 1, '}', true) { assert false }
	if _ := p.extend('call', 'other', 'demo', 1, '}', true) { assert false }
	if _ := p.extend('call', 'lookup', 'other', 1, '}', true) { assert false }
	if _ := p.extend('call', 'lookup', 'demo', 1, 'a'.repeat(4096), true) { assert false }
}

fn test_archive_private_block_once_on_expiry_abort_and_loss() ! {
	root := os.join_path(os.temp_dir(), 'lost-call-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('mapper')
	actor := 'mapper@' + user
	traces := argument_cases()!.recovery_cases
	assert traces.len == 6
	for path in ['abort', 'expiry', 'failure'] {
		for trace in traces {
			job := rand.uuid_v4()
			id := create_read_room(root, actor, job)!
			start := claim(root, 'shop', actor, id, job)!.as_map()
			lease := str_field(start, 'lease')
			request := str_field(start, 'toolRequestId')
			p := ToolPrefix{trace.id, trace.name, 'demo', trace.prefix, 1}
			preview_tool(root, 'shop', actor, id, job, lease, request, p)!
			if _ := preview_tool(root, 'shop', actor, id, job, lease, request, p) { assert false }
			if _ := respond(root, 'shop', actor, id, job, lease, read_answer()) { assert false }
			for view in [task_info(root, 'shop', id, job)!, read(root, 'shop', id)!, room_task_graph(root, 'shop', id)!] {
				assert !encode(view).contains('toolPartial') && !encode(view).contains('depot')
			}
			match path {
				'abort' {
					args := {
						'id':        json2.Any(id)
						'action':    'abort'
						'revision':  3
						'requestId': rand.uuid_v4()
						'taskId':    job
					}
					abort(root, 'shop', actor, args)!
					abort(root, 'shop', actor, args)!
				}
				'expiry' {
					next := checkpoint(root, 'shop', actor, id, job, .claim, '', {}, false,
						field(start, 'leaseUntil').i64())!.as_map()
					assert str_field(next, 'lease') != lease && 'toolPartial' !in next
					assert str_field(next, 'toolRequestId') == request
				}
				else { fail(root, 'shop', actor, id, job, lease, false)! }
			}
			if _ := preview_tool(root, 'shop', actor, id, job, lease, request, p) { assert false }
			for rev in [4, 6] {
				if _ := interrupted_tool(root, 'shop', actor, id, job, rev) { assert false }
			}
			if _ := interrupted_tool(root, 'shop', 'mapper@' + sha('other'), id, job, 5) { assert false }
			if _ := interrupted_tool(root, 'shop', actor, id, rand.uuid_v4(), 5) { assert false }
			saved := interrupted_tool(root, 'shop', actor, id, job, 5)!.as_map()
			assert str_field(saved, 'prefix') == trace.prefix
			assert str_field(saved, 'stopReason') == 'aborted'
			assert field(saved, 'attempt').int() == 1
			content := field(saved, 'content').as_array()
			assert content.len == 1 && str_field(content[0].as_map(), 'type') == 'toolCall'
			assert str_field(content[0].as_map(), 'id') == trace.id
			assert str_field(content[0].as_map(), 'name') == trace.name
			assert encode(field(content[0].as_map(), 'arguments')) == trace.arguments
			room := read(root, 'shop', id)!
			assert !encode(room).contains('depot') && !encode(room).contains('toolPartial')
			assert field(room.as_map(), 'revision').int() == 5
			assert field(room.as_map(), 'messageCount').int() == 1
		}
	}
	assert field(usage(root, 'shop', user)!.as_map(), 'responses').int() == 0
}

fn test_partial_call_requires_contiguous_identity_and_current_round() ! {
	root := os.join_path(os.temp_dir(), 'tool-parts-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('mapper')
	actor := 'mapper@' + user
	job := rand.uuid_v4()
	id := create_read_room_limit(root, actor, job, 2)!
	start := claim(root, 'shop', actor, id, job)!.as_map()
	lease := str_field(start, 'lease')
	request := str_field(start, 'toolRequestId')
	p := ToolPrefix{'private_provider_id', 'locate', 'demo', '{"query":"ve', 1}
	for invalid in [ToolPrefix{...p, frames: 13}, ToolPrefix{...p, model: 'other'},
		ToolPrefix{...p, arguments: r'{"pass\u0077ord":"private'}, ToolPrefix{...p, arguments: '[]'}] {
		if _ := preview_tool(root, 'shop', actor, id, job, lease, request, invalid) { assert false }
	}
	preview_tool(root, 'shop', actor, id, job, lease, request, p)!
	next := p.extend(p.id, p.name, p.model, 1, 'hicle', true)!
	for invalid in [ToolPrefix{...next, name: 'other'}, ToolPrefix{...next, id: 'other'},
		ToolPrefix{...next, arguments: '{"query":"wrong'}] {
		if _ := preview_tool(root, 'shop', actor, id, job, lease, request, invalid) { assert false }
	}
	preview_tool(root, 'shop', actor, id, job, lease, request, next)!
	mut changed := read_call()
	changed['arguments'] = '{"query":"new"}'
	if _ := tool_intent(root, 'shop', actor, id, job, lease, changed) { assert false }
	saved := tool_intent(root, 'shop', actor, id, job, lease, read_call())!.as_map()
	assert 'toolPartial' !in saved
	if _ := interrupted_tool(root, 'shop', actor, id, job, 6) { assert false }
	current := str_field(field(saved, 'toolIntent').as_map(), 'requestId')
	other := ToolPrefix{...p, id: 'call_next'}
	if _ := preview_tool(root, 'shop', actor, id, job, lease, current, other) { assert false }
	next_tool_result(root, 'shop', actor, id, job, lease, sha('lookup'), current)!
	if _ := preview_tool(root, 'shop', actor, id, job, lease, request, other) { assert false }
	if _ := preview_tool(root, 'shop', actor, id, job, lease, current, p) { assert false }
	preview_tool(root, 'shop', actor, id, job, lease, current, other)!
	fail(root, 'shop', actor, id, job, lease, false)!
	assert str_field(interrupted_tool(root, 'shop', actor, id, job, 9)!.as_map(), 'prefix') == other.arguments
	assert field(usage(root, 'shop', user)!.as_map(), 'responses').int() == 1
}
