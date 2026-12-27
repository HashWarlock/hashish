module extensions

import hashish.internal.model { ModelToolCall, field, parse_json, sha }
import hashish.internal.schema
import json2
import time

const one_read_policy = '{
	"productId":"dispatch","master":"master","agents":{"master":[]},
	"extensions":{"ext.model-read":{"protocol":1,"kind":"tool","digest":"DIGEST","maxToolCalls":1,
		"input":{"requestId":"string","prompt":"string","context":"object"},
		"output":{"text":"string","model":"string","inputTokens":"integer","outputTokens":"integer"}}},
	"tools":["ext.model-read"],"skills":{},"toolchains":["v-native","extension-v1"],
	"mcps":[],"productManagement":[],"directives":[]
}'

const one_read_offer = '{"toolMode":"read","modelTools":[{"name":"lookup","description":"Find a record","inputSchema":{"type":"object"}}]}'
const one_read_frame = r'{"protocol":1,"name":"ext.model-read","toolCall":{"id":"call_1","name":"lookup","arguments":"{\"query\":\"review\",\"limit\":2}","model":"local","inputTokens":7,"outputTokens":4}}'
const one_read_answer = '{"protocol":1,"name":"ext.model-read","output":{"text":"Ready","model":"local","inputTokens":7,"outputTokens":1}}'

fn review_read_worker(candidate string) !Manifest {
	data := parse_json(candidate.replace('DIGEST', sha('test read worker')))!.as_map()
	spec := schema.catalog_schema($embed_file('@VMODROOT/schemas/harness.schema.json').to_string())!
	spec.validate(data, 'test')!
	name := field(data, 'tools').as_array()[0].str()
	return registry(data, [name], ['v-native', 'extension-v1'])![name]!
}

fn test_model_read_registry_requires_bounded_calls_and_no_retry_or_poll() ! {
	worker := review_read_worker(one_read_policy)!
	assert worker.max_tool_calls == 1 && worker.max_polls == 0 && worker.retry.len == 0
	assert worker.model_interface() && !worker.can_poll()
	base := review_read_worker(one_read_policy.replace('"maxToolCalls":1,', ''))!
	assert base.max_tool_calls == 0
	for cap in 2 .. 5 {
		assert review_read_worker(one_read_policy.replace('"maxToolCalls":1', '"maxToolCalls":' + cap.str()))!.max_tool_calls == cap
	}
	for value in ['0', '-1', '5', '4294967298', '1.5', '"1"', 'null', 'true', '[]', '{}'] {
		if _ := review_read_worker(one_read_policy.replace('"maxToolCalls":1', '"maxToolCalls":' + value)) {
			assert false, value
		}
	}
	retry := '"retry":{"enabled":false,"maxRetries":0,"baseDelayMs":2000,"maxAgentDelayMs":60000},'
	for extra in [retry, '"maxPolls":1,', retry + '"maxPolls":1,', '"cancelDeferred":true,'] {
		if _ := review_read_worker(one_read_policy.replace('"input":', extra + '"input":')) {
			assert false
		}
	}
	for invalid in [
		one_read_policy.replace('ext.model-read', 'ext.lookup'),
		one_read_policy.replace('"context":"object"', '"context":"string"'),
		one_read_policy.replace('"text":"string"', '"debug":"string"'),
		one_read_policy.replace('"kind":"tool"', '"kind":"connector"'),
	] {
		if _ := review_read_worker(invalid) {
			assert false
		}
	}
}

fn reject_read_frame(worker Manifest, frame string, stream ModelStream, packet map[string]json2.Any) {
	if _ := worker.read_response(frame, stream, packet) {
		assert false, 'Unexpected completed answer'
	} else {
		assert err !is ModelToolCall && err.msg() == invalid_response, err.msg()
	}
}

fn test_read_proposal_stays_private_and_is_not_a_final_answer() ! {
	worker := review_read_worker(one_read_policy)!
	packet := parse_json(one_read_offer)!.as_map()
	stream := ModelStream{}
	if _ := worker.read_response(one_read_frame, stream, packet) {
		assert false
	} else {
		assert err is ModelToolCall
		if err is ModelToolCall {
			assert err.msg() == 'Model requested a catalog read'
			assert err.detail == field(parse_json(one_read_frame)!.as_map(), 'toolCall').as_map()
		}
	}
	if _ := worker.finish_response(one_read_frame, stream) {
		assert false
	} else {
		assert err !is ModelToolCall && err.msg() == invalid_response
	}
	for ctx in [packet,
		parse_json(one_read_offer.replace('"toolMode":', '"toolResult":{},"toolMode":'))!.as_map()] {
		result := worker.read_response(one_read_answer, stream, ctx)!
		assert result == field(parse_json(one_read_answer)!.as_map(), 'output')
	}
	for state in [ModelStream{ fragment: '\x1e{' },
		ModelStream{ count: 1, model: 'local', text: 'Rea' }] {
		reject_read_frame(worker, one_read_frame, state, packet)
	}
	for unavailable in [
		Manifest{ ...worker, max_tool_calls: 0 },
		Manifest{ ...worker, max_tool_calls: 5 },
		Manifest{ ...worker, max_polls: 1 },
		Manifest{
			...worker
			retry: {
				'enabled': json2.Any(false)
			}
		},
		Manifest{ ...worker, kind: 'connector' },
	] {
		reject_read_frame(unavailable, one_read_frame, stream, packet)
	}
	if _ := worker.invoke({
		'context': json2.Any(packet)
	}) {
		assert false
	} else {
		assert err.msg() == 'Model tool use requires a Vroom generation'
	}
}

fn test_model_read_requires_current_selection_and_cannot_recurse() ! {
	worker := review_read_worker(one_read_policy.replace('"input":{',
		'"modelIds":["local","alternate"],"input":{"modelId":"string",'))!
	stream := ModelStream{ expected_model: 'local' }
	packet := parse_json(one_read_offer)!.as_map()
	if _ := worker.read_response(one_read_frame, stream, packet) {
		assert false
	} else {
		assert err is ModelToolCall
	}
	for invalid in [
		'{}',
		'{"toolMode":"read"}',
		'{"toolMode":"read","modelTools":[]}',
		'{"toolMode":"read","modelTools":null}',
		'{"toolMode":"read","modelTools":{"name":"lookup"}}',
		one_read_offer.replace('lookup', 'other'),
		one_read_offer.replace('"toolMode":"read",', ''),
		one_read_offer.replace('"read"', '"write"'),
		one_read_offer.replace('"toolMode":', '"toolResult":null,"toolMode":'),
		one_read_offer.replace('"toolMode":', '"toolResult":{"id":"call_1"},"toolMode":'),
	] {
		reject_read_frame(worker, one_read_frame, stream, parse_json(invalid)!.as_map())
	}
	for expected in ['', 'alternate', 'unlisted'] {
		reject_read_frame(worker, one_read_frame, ModelStream{ expected_model: expected }, packet)
	}
	reject_read_frame(worker, one_read_frame.replace('"local"', '"alternate"'), stream, packet)
}

fn test_read_frames_reject_ambiguous_or_mixed_payloads() ! {
	worker := review_read_worker(one_read_policy)!
	packet := parse_json(one_read_offer)!.as_map()
	for raw in [
		'',
		'null',
		'[]',
		one_read_frame + '{}',
		one_read_frame + '\xff',
		one_read_frame.replace('"protocol":1', '"protocol":1e0'),
		one_read_frame.replace('"protocol":1', '"protocol":1,"protocol":1'),
		one_read_frame.replace('"toolCall":', '"toolCall":{},"toolCall":'),
		one_read_frame.replace('"toolCall":', '"output":{},"toolCall":'),
		one_read_frame.replace('"toolCall":', '"failure":{"httpStatus":500},"toolCall":'),
		one_read_frame.replace('"toolCall":', '"deferred":{},"toolCall":'),
		one_read_frame.replace('"id":', '"extra":"private","id":'),
		one_read_frame.replace('"id":', r'"id":"call_1","\u0069d":'),
		one_read_frame.replace('ext.model-read', 'ext.model-other'),
		one_read_frame.replace('call_1', 'call/1'),
		one_read_frame.replace('call_1', 'x'.repeat(129)),
		one_read_frame.replace('lookup', 'context.query'),
		one_read_frame.replace('"local"', '"invalid model"'),
		one_read_frame.replace('"inputTokens":7', '"inputTokens":"7"'),
		one_read_frame.replace('"inputTokens":7', '"inputTokens":10000001'),
		one_read_frame.replace('"outputTokens":4', '"outputTokens":-1'),
		one_read_frame.replace('"outputTokens":4', '"outputTokens":4.0000000000000001'),
		one_read_frame.replace(r'\"limit\":2', r'\"limit\":2.0'),
		one_read_frame.replace(r'\"limit\":2', r'\"limit\":2,\"limit\":3'),
		one_read_frame.replace(r'\"limit\":2', r'\"limit\":2,\"l\\u0069mit\":3'),
		one_read_frame.replace(r'\"limit\":2', r'\"limit\":'),
		one_read_frame.replace('review', 'x'.repeat(4097)),
	] {
		reject_read_frame(worker, raw, ModelStream{}, packet)
	}
}

fn test_plain_worker_accepts_metadata_without_a_read_grant() ! {
	worker := review_read_worker(one_read_policy.replace('"maxToolCalls":1,', ''))!
	context := parse_json(one_read_offer.replace('"toolMode":"read",', ''))!
	assert worker.input_model({
		'requestId': json2.Any('3df4fb1b-8658-48ea-a8dd-7326a1f52ba2')
		'prompt':    'Review'
		'context':   context
	})! == ''
	assert worker.finish_response(one_read_answer, ModelStream{})! == field(parse_json(one_read_answer)!.as_map(), 'output')
	reject_read_frame(worker, one_read_frame, ModelStream{}, context.as_map())
	if _ := worker.finish_response(one_read_frame, ModelStream{}) {
		assert false
	} else {
		assert err !is ModelToolCall && err.msg() == invalid_response
	}
}

fn test_prompt_limit_controls_continuations_independently_of_worker_ceiling() ! {
	worker := review_read_worker(one_read_policy.replace('"maxToolCalls":1', '"maxToolCalls":3'))!
	stream := ModelStream{}
	packet := parse_json(one_read_offer)!.as_map()
	for bad in [json2.Any(1), 0, 4, 4294967298, 2.5, '2', true, json2.null] {
		mut request := packet.clone()
		request['toolCallLimit'] = bad
		reject_read_frame(worker, one_read_frame, stream, request)
		reject_read_frame(worker, one_read_answer, stream, request)
	}
	first := json2.Any({
		'id':        json2.Any('call_1')
		'name':      'lookup'
		'arguments': '{"query":"inventory"}'
		'output':    '[]'
	})
	mut next := first.as_map().clone()
	next['id'] = 'call_2'
	mut ctx := parse_json(one_read_offer)!.as_map().clone()
	ctx['toolCallLimit'] = 2
	ctx['toolResults'] = [first]
	reject_read_frame(worker, one_read_frame, stream, ctx)
	assert worker.read_response(one_read_answer, stream, ctx)! == field(parse_json(one_read_answer)!.as_map(), 'output')
	if _ := worker.read_response(one_read_frame.replace('call_1', 'call_2'), stream, ctx) {
		assert false
	} else {
		assert err is ModelToolCall
	}
	ctx['toolResults'] = [first, json2.Any(next)]
	reject_read_frame(worker, one_read_frame.replace('call_1', 'call_3'), stream, ctx)
	assert worker.read_response(one_read_answer, stream, ctx)! == field(parse_json(one_read_answer)!.as_map(), 'output')
	for bad in [json2.Any([first, first]), json2.Any([first, json2.Any(next), first]),
		json2.Any([]json2.Any{}), first, json2.Any(json2.null)] {
		mut invalid := ctx.clone()
		invalid['toolResults'] = bad
		reject_read_frame(worker, one_read_answer, stream, invalid)
	}
	ctx['toolResult'] = first
	reject_read_frame(worker, one_read_answer, stream, ctx)
}

fn test_catalog_discovery_requires_separate_registry_approval_and_only_search_first() ! {
	for capacity in [0, 1, 2, 3, 4, 5] {
		for flag in ['true', 'false', '"true"', '1', 'null'] {
			ceiling := if capacity == 0 { '' } else { '"maxToolCalls":' + capacity.str() + ',' }
			policy := one_read_policy.replace('"maxToolCalls":1,', ceiling + '"allowToolSearch":' + flag + ',')
			if approved := review_read_worker(policy) {
				assert flag == 'true' && capacity in [2, 3, 4]
				assert approved.allow_tool_search && approved.max_tool_calls == capacity
			} else {
				assert flag != 'true' || capacity !in [2, 3, 4], err.msg()
			}
		}
	}
	ordinary := review_read_worker(one_read_policy.replace('"maxToolCalls":1', '"maxToolCalls":2'))!
	assert !ordinary.allow_tool_search
	approved := Manifest{ ...ordinary, allow_tool_search: true }
	mut packet := parse_json(one_read_offer.replace('lookup', 'tool_search'))!.as_map().clone()
	packet['toolSearchDigest'] = sha('approved aliases')
	packet['toolCallLimit'] = 2
	request := one_read_frame.replace('lookup', 'tool_search')
	stream := ModelStream{}
	mut leaked := packet.clone()
	leaked['saveToolMatches'] = true
	reject_read_frame(approved, request, stream, leaked)
	leaked.delete('saveToolMatches')
	leaked['includeSavedTools'] = true
	reject_read_frame(approved, request, stream, leaked)
	leaked.delete('includeSavedTools')
	leaked['initialToolCount'] = 1
	reject_read_frame(approved, request, stream, leaked)
	reject_read_frame(ordinary, request, stream, packet)
	reject_read_frame(approved, one_read_frame, stream, packet)
	reject_read_frame(approved, request.replace(r'limit\":2', r'limit\":9'), stream, packet)
	if _ := approved.read_response(request, stream, packet) {
		assert false
	} else {
		assert err is ModelToolCall
	}
	packet['modelTools'] = [json2.Any({'name': json2.Any('tool_search')}), json2.Any({'name': json2.Any('lookup')})]
	reject_read_frame(approved, one_read_frame, stream, packet)
	reject_read_frame(approved, one_read_answer, stream, packet)
	packet['initialToolCount'] = 1
	if _ := approved.read_response(one_read_frame, stream, packet) {
		assert false
	} else {
		assert err is ModelToolCall
	}
	reject_read_frame(ordinary, one_read_frame, stream, packet)
	packet.delete('toolSearchDigest')
	reject_read_frame(approved, one_read_frame, stream, packet)
}

fn test_tool_streams_require_manifest_consent_and_one_matching_final_call() ! {
	legacy := review_read_worker(one_read_policy)!
	source := one_read_policy.replace('"maxToolCalls":1,', '"maxToolCalls":1,"streamToolCalls":true,')
	worker := review_read_worker(source)!
	assert worker.stream_tool_calls && !legacy.stream_tool_calls
	for bad in [source.replace('"maxToolCalls":1,', ''), source.replace('true,', 'false,'),
		source.replace('true,', '1,'), source.replace('true,', 'null,')] {
		if _ := review_read_worker(bad) { assert false }
	}
	request := 'c8820af4-5693-4bef-bbe0-4ac60ab963c6'
	packet := parse_json(one_read_offer)!.as_map()
	input := {
		'requestId': json2.Any(request)
		'context':   packet
	}
	raw := r'{"protocol":1,"name":"ext.model-read","model":"local","toolDelta":{"id":"call_1","name":"lookup","sequence":0,"arguments":"{\"query\":\"rev"}}'
	last := r'{"protocol":1,"name":"ext.model-read","model":"local","toolDelta":{"id":"call_1","name":"lookup","sequence":1,"arguments":"iew\",\"limit\":2}"}}'
	mut a := ModelStream{name: worker.name, expected_model: 'local'}
	legacy.configure_stream(mut a, input, StreamObserver{})!
	if _ := a.consume('\x1e' + raw + '\n', 0) { assert false }
	worker.configure_stream(mut a, input, StreamObserver{})!
	for bad in [raw.replace('"lookup"', '"other"'), raw.replace(':0,', ':0.0,'),
		raw.replace('"sequence":0', '"sequence":0,"sequence":0'), raw.replace('local', 'other'),
		raw.replace('call_1', 'bad id'), last, raw.replace('"model":', '"delta":"x","model":'),
		'{"protocol":1,"name":"ext.model-read","model":"local","delta":"unsafe"}'] {
		mut stream := a
		if _ := stream.consume('\x1e' + bad + '\n', 0) { assert false, bad }
	}
	updates := chan string{cap: 3}
	mut live := ModelStream{name: worker.name}
	worker.configure_stream(mut live, input, arguments: fn [updates] (key string, p model.ToolPrefix) ! {
		updates <- key + ':' + p.arguments
	})!
	for b in ('\x1e' + raw + '\n').bytes() {
		assert live.consume([b].bytestr(), 0)! == ''
	}
	assert live.consume('', 99 * time.millisecond)! == '' && updates.len == 0
	assert live.consume('', 100 * time.millisecond)! == '' && updates.len == 1
	first := <-updates
	assert first == request + ':{"query":"rev'
	reject_read_frame(worker, one_read_frame, live, packet)
	reject_read_frame(worker, one_read_answer, live, packet)
	for wrong in [raw, last.replace('call_1', 'call_2'), last.replace('local', 'other')] {
		mut branch := live
		if _ := branch.consume('\x1e' + wrong + '\n', 0) { assert false }
	}
	assert live.consume('\x1e' + last + '\n' + one_read_frame, 110 * time.millisecond)! == one_read_frame
	assert updates.len == 0 && live.count == 0
	reject_read_frame(worker, one_read_frame.replace('review', 'changed'), live, packet)
	reject_read_frame(worker, one_read_frame.replace('call_1', 'call_2'), live, packet)
	reject_read_frame(legacy, one_read_frame, live, packet)
	if _ := worker.read_response(one_read_frame, live, packet) { assert false }
	else { assert err is ModelToolCall }
}
