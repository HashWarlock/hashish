module extension

import json2

struct ReadInput {
	context map[string]json2.Any @[required]
}

struct ReadAnswer {
	text string
}

const read_worker = 'ext.model-local'
const read_request_frame = '{"protocol":1,"name":"ext.model-local","kind":"tool","input":{"context":{"toolMode":"read","modelTools":[{"name":"lookup","description":"Find records","inputSchema":{"type":"object"}}]}}}'

fn propose_read(_ ReadInput) !ReadAnswer {
	return model_tool_call('call_1', 'lookup', '{"id":2}', 'local:1', 15, 4)
}

fn test_read_proposal_closed_frame_and_gate() ! {
	reply := respond[ReadInput, ReadAnswer](read_request_frame, .tool, read_worker, propose_read)!
	assert reply == r'{"protocol":1,"name":"ext.model-local","toolCall":{"id":"call_1","name":"lookup","arguments":"{\"id\":2}","model":"local:1","inputTokens":15,"outputTokens":4}}'
	for bad in [
		read_request_frame.replace('"read"', '"write"'),
		read_request_frame.replace('"toolMode":"read",', ''),
		read_request_frame.replace('"toolMode":', '"toolResult":null,"toolMode":'),
		read_request_frame.replace('"lookup"', '"other"'),
		read_request_frame.replace('"lookup"', '"lookup","name":"lookup"'),
		read_request_frame.replace('"description":', '"extension":true,"description":'),
		read_request_frame.replace('"type":', '"type":"array","t\\u0079pe":'),
		read_request_frame.replace('"object"', '"string"'),
		read_request_frame.replace('"Find records"', '"' + 'x'.repeat(32768) + '"'),
		read_request_frame.replace('"protocol":1', '"protocol":1.0000000000000001'),
	] {
		if _ := respond[ReadInput, ReadAnswer](bad, .tool, read_worker, propose_read) {
			assert false
		}
	}
	if _ := respond[ReadInput, ReadAnswer](read_request_frame.replace(read_worker, 'ext.other'),
		.tool, 'ext.other', propose_read) {
		assert false
	}
	if _ := respond[ReadInput, ReadAnswer](read_request_frame.replace('"tool"', '"connector"'),
		.connector, read_worker, propose_read) {
		assert false
	}
}

fn test_read_argument_bounds_and_strict_json() {
	for invalid in ['', '[]', 'null', 'true', '1', 'raw', '{}{}', '{"bad":}', '{"key":1,"key":2}',
		r'{"list":[{"id":1,"\u0069d":2}]}', '{"x":"\xff"}', '{"x":"' + 'a'.repeat(4089) + '"}'] {
		assert model_tool_call('call_1', 'lookup', invalid, 'local:1', 1, 1) !is ProposedRead
	}
	assert model_tool_call('z'.repeat(128), 'a'.repeat(64), '{"x":"' + 'a'.repeat(4088) + '"}',
		'local:1', 0, 10000000) is ProposedRead
	for id in ['', 'a'.repeat(129), 'a/2', 'a\n', 'a!b'] {
		assert model_tool_call(id, 'lookup', '{}', 'local:1', 1, 1) !is ProposedRead
	}
	for name in ['', 'a'.repeat(65), 'context.query', 'LOOKUP', '1id', '_id'] {
		assert model_tool_call('call_1', name, '{}', 'local:1', 1, 1) !is ProposedRead
	}
	assert model_tool_call('call_1', 'lookup', '{}', 'bad model', 1, 1) !is ProposedRead
	assert model_tool_call('call_1', 'lookup', '{}', 'local:1', -1, 1) !is ProposedRead
	assert model_tool_call('call_1', 'lookup', '{}', 'local:1', 1, 10000001) !is ProposedRead
}

const prior_read = r'{"id":"call_0","name":"lookup","arguments":"{\"id\":1}","output":"prior"}'

fn read_frame_with(fields string) string {
	return read_request_frame.replace('"toolMode":', fields + ',"toolMode":')
}

fn test_sdk_rechecks_call_budget_and_ids_even_when_handler_ignores_them() ! {
	expected := respond[ReadInput, ReadAnswer](read_request_frame, .tool, read_worker, propose_read)!
	first := read_frame_with('"toolCallLimit":2')
	next := read_frame_with('"toolCallLimit":2,"toolResults":[' + prior_read + ']')
	nested := next.replace('"toolMode":', '"metadata":{"toolCallLimit":1.5},"toolMode":')
	for body in [first, next, nested] {
		assert respond[ReadInput, ReadAnswer](body, .tool, read_worker, propose_read)! == expected
	}
	other := prior_read.replace('call_0', 'call_2')
	for body in [
		next.replace('call_0', 'call_1'),
		next.replace(prior_read, prior_read + ',' + other),
		next.replace('"toolCallLimit":2', '"toolCallLimit":3').replace(prior_read, prior_read + ',' + prior_read),
		next.replace('call_0', 'call 0'),
		next.replace('lookup","arguments', 'unknown","arguments'),
		next.replace('"toolCallLimit":2,', ''),
		next.replace('"toolCallLimit":2,', r'"tool\u0043allLimit":2.0,'),
		next.replace('"toolMode":"read",', ''),
		next.replace('"toolResults":', '"toolResult":' + other + ',"toolResults":'),
		next.replace('"toolResults":', '"toolResults":[],"toolResults":'),
		next.replace(r'{\"id\":1}', r'{\"id\":0,\"id\":1}'),
		next.replace('"output":"prior"', '"output":"prior","output":"more"'),
	] {
		if _ := respond[ReadInput, ReadAnswer](body, .tool, read_worker, propose_read) {
			assert false, body
		}
	}
}

fn test_sequential_protocol_requires_explicit_integer_limit_and_closed_results() ! {
	for raw in ['1', '0', '-1', '5', '4294967298', '2.0', '2.0000000000000001', '2e0', '"2"', 'true',
		'null', '[]', '{}'] {
		body := read_frame_with('"toolCallLimit":' + raw)
		if _ := respond[ReadInput, ReadAnswer](body, .tool, read_worker, propose_read) {
			assert false, raw
		}
	}
	for raw in ['[]', 'null', 'false', prior_read, '[null]', '[{}]',
		'[' + prior_read.replace('"output":"prior"', '"additional":true,"output":"prior"') + ']',
		'[' + prior_read.replace('"output":"prior"', '"output":5') + ']',
		'[' + prior_read.replace('"output":"prior"', '"output":""') + ']',
		'[' + prior_read.replace('"output":"prior"', '"output":"' + 'x'.repeat(16385) + '"') + ']',
		'[' + prior_read.replace('"output":"prior"', '"output":"' + 'x'.repeat(16384) + '"') +
			',' + prior_read.replace('call_0', 'call_2').replace('prior', 'y'.repeat(16384)) + ']'] {
		body := read_frame_with('"toolCallLimit":4,"toolResults":' + raw)
		if _ := respond[ReadInput, ReadAnswer](body, .tool, read_worker, propose_read) {
			assert false
		}
	}
	body := read_frame_with('"toolCallLimit":2,"toolResults":[' + prior_read + ']')
	frame := json2.decode[map[string]json2.Any](body, strict: true)!
	context := frame['input']!.as_map()['context']!.as_map()
	turn := read_turn(context)!
	assert turn.limit == 2 && turn.results.len == 1
	assert turn.results[0].arguments == '{"id":1}' && turn.results[0].output == 'prior'
	assert turn.allows('call_1', 'lookup') && !turn.allows('call_0', 'lookup')
	if _ := read_tools(context) {
		assert false
	}
	if _ := read_result(context, turn.tools) {
		assert false
	}
}

const discovery_marker = 'sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
const discovery_offer = '{"name":"tool_search","description":"Search catalog tools","inputSchema":' +
	search_schema + '}'
const discovery_lookup = '{"name":"lookup","description":"Look up","inputSchema":{"type":"object"}}'
const discovered = r'{"name":"tool_search","id":"s1","arguments":"{\"query\":\"entries\",\"limit\":1}","output":"Search results"}'

fn discovery_frame(context string) string {
	return '{"protocol":1,"name":"ext.model-local","kind":"tool","input":{"context":' + context + '}}'
}

fn discovery_request(offers string, results string) string {
	history := if results == '' { '' } else { ',"toolResults":[' + results + ']' }
	return '{"toolMode":"read","toolCallLimit":3,"toolSearchDigest":"' + discovery_marker +
		'","modelTools":[' + offers + ']' + history + '}'
}

fn test_discovery_accepts_only_declared_tools_in_order() ! {
	first := discovery_request(discovery_offer, '')
	expanded := discovery_offer + ',' + discovery_lookup
	second := discovery_request(expanded, discovered)
	proposal := respond[ReadInput, ReadAnswer](discovery_frame(second), .tool, read_worker,
		propose_read)!
	assert proposal.contains('"name":"lookup"')
	assert !proposal.contains(discovery_marker)
	for bad in [
		first,
		discovery_request(discovery_offer, discovered),
		discovery_request(discovery_lookup, discovered),
		discovery_request(expanded, ''),
		discovery_request(expanded, prior_read + ',' + discovered),
		discovery_request(expanded, discovered + ',' + prior_read + ',' + discovered.replace('s1', 's2')),
		discovery_request(expanded + ',' + discovery_lookup.replace('lookup', 'other'), discovered),
		second.replace(discovery_marker, discovery_marker.to_upper()),
		second.replace(discovery_marker, 'sha256:invalid'),
		second.replace(discovery_marker, discovery_marker[..70]),
		second.replace('"toolCallLimit":3,', ''),
		second.replace('"toolMode":"read",', ''),
		second.replace('"toolMode":', '"toolSearch":{"names":["hidden"]},"toolMode":'),
		second.replace('"toolMode":', '"allowToolSearch":true,"toolMode":'),
		second.replace('"toolMode":', '"saveToolMatches":true,"toolMode":'),
		second.replace('"maximum":8', '"maximum":9'),
		second.replace('"additionalProperties":false', '"additionalProperties":true'),
		second.replace(r'\"limit\":1', r'\"limit\":0'),
	] {
		if _ := respond[ReadInput, ReadAnswer](discovery_frame(bad), .tool, read_worker, propose_read) {
			assert false, bad
		}
	}
}

fn test_discovery_argument_validation_only_applies_to_marked_turns() ! {
	first := discovery_request(discovery_offer, '')
	unmarked := first.replace('"toolSearchDigest":"' + discovery_marker + '",', '')
	for raw in ['{"query":"entries"}', '{"query":"🗂️","limit":8}', '{"query":"' +
		'ü'.repeat(250) + '"}', '{}', '{"query":false}', '{"query":" "}', r'{"query":"a\nb"}',
		'{"query":"' + 'ü'.repeat(251) + '"}', '{"query":"a","extra":true}',
		'{"query":"a","limit":"1"}', '{"query":"a","limit":9}', '{"query":"a","limit":0}',
		'{"query":"a","limit":1.0}', '{"query":"a","limit":1.0000000000000001}',
		'{"query":"a","limit":2e0}', '{"query":"a","limit":null}'] {
		search := fn [raw] (_ ReadInput) !ReadAnswer {
			return model_tool_call('s1', 'tool_search', raw, 'local:1', 10, 1)
		}
		// An ordinary registered skill may have the same alias.
		assert respond[ReadInput, ReadAnswer](discovery_frame(unmarked), .tool, read_worker, search)!.contains('"toolCall"')
		valid := raw in ['{"query":"entries"}', '{"query":"🗂️","limit":8}', '{"query":"' +
			'ü'.repeat(250) + '"}']
		if reply := respond[ReadInput, ReadAnswer](discovery_frame(first), .tool, read_worker,
			search) {
			assert valid && reply.contains('"toolCall"'), raw
		} else {
			assert !valid, err.msg()
		}
	}
}

fn test_saved_catalog_declarations_are_an_explicit_ordered_prefix() ! {
	offers := discovery_offer + ',' + discovery_lookup
	other := discovery_lookup.replace('lookup', 'extra')
	initial := '"initialToolCount":1,'
	first := '{' + initial + discovery_request(offers, '')[1..]
	more := '{' + initial + discovery_request(offers + ',' + other, prior_read + ',' + discovered)[1..]
	for packet in [first, more, first.replace('"toolMode":', '"notes":{"initialToolCount":2.5},"toolMode":')] {
		reply := respond[ReadInput, ReadAnswer](discovery_frame(packet), .tool, read_worker,
			propose_read)!
		assert reply.contains('"name":"lookup"')
		assert !reply.contains('initialToolCount')
	}
	turn := read_turn(json2.decode[map[string]json2.Any](more, strict: true)!)!
	assert turn.discovery && turn.tools.map(it.name) == ['tool_search', 'lookup', 'extra']
	assert turn.results.map(it.name) == ['lookup', 'tool_search']
	assert turn.allows('r2', 'extra')
	assert !turn.allows('s1', 'extra') && !turn.allows('r2', 'unknown')
	// The new alias cannot precede its search, nor can an ordinary read
	// increase the number of available declarations.
	mut invalid := [
		first.replace(initial, ''),
		first.replace(initial, '"initialToolCount":2,'),
		first.replace('"toolSearchDigest":"' + discovery_marker + '",', ''),
		first.replace('"toolCallLimit":3,', ''),
		first.replace(discovery_offer + ',', ''),
		first.replace(discovery_lookup, discovery_lookup + ',' + other),
		first.replace(initial, initial + '"includeSavedTools":true,'),
		first.replace(initial, initial + r'"initialTool\u0043ount":1,'),
		more.replace(prior_read, prior_read.replace('lookup', 'extra')),
		more.replace(discovery_lookup, other + ',' + discovery_lookup),
		more.replace(',' + discovered, ''),
		more.replace(other, other + ',' + discovery_lookup.replace('lookup', 'third')),
	]
	for raw in ['0', '-1', '32', '4294967297', '1.0', '1.0000000000000001', '1e0', '"1"', 'true',
		'null', '[]', '{}'] {
		invalid << first.replace(initial, r'"initialTool\u0043ount":' + raw + ',')
	}
	for bad in invalid {
		if _ := respond[ReadInput, ReadAnswer](discovery_frame(bad), .tool, read_worker, propose_read) {
			assert false, bad
		}
	}
	// The marker is absent in the single-read protocol.
	for control in ['"initialToolCount":1', '"includeSavedTools":false'] {
		frame := read_frame_with(control + ',"toolResult":' + prior_read)
		context := json2.decode[map[string]json2.Any](frame, strict: true)!['input']!.as_map()['context']!.as_map()
		if _ := read_tools(context) { assert false }
		if _ := read_result(context, turn.tools) { assert false }
		if _ := read_turn(context) { assert false }
		if _ := respond[ReadInput, ReadAnswer](frame, .tool, read_worker, fn (_ ReadInput) !ReadAnswer {
			return ReadAnswer{'done'}
		}) { assert false }
	}
	mut aliases := [discovery_offer]
	for n in 1 .. 32 {
		aliases << discovery_lookup.replace('lookup', 'lookup_' + n.str())
		packet := '{"initialToolCount":' + n.str() + ',' + discovery_request(aliases.join(','), '')[1..]
		active := read_turn(json2.decode[map[string]json2.Any](packet, strict: true)!)!
		assert active.tools.len == n + 1
		assert active.allows('q1', 'lookup_' + n.str())
	}
}

fn test_private_tool_frame_encodes_the_original_piece_only() ! {
	part := ToolDelta{'id_1', 'lookup', 1, 'split"\\\n東京'}
	frame := argument_frame(read_worker, 'local', part)!
	assert frame[0] == 0x1e && frame.count('\n') == 1 && frame.ends_with('\n')
	packet := json2.decode[map[string]json2.Any](frame[1..], strict: true)!
	assert packet.len == 4 && packet['model']! == json2.Any('local')
	obj := packet['toolDelta']!.as_map()
	assert obj['arguments']!.str() == part.arguments && obj['sequence']!.int() == 1
	for invalid in [ToolDelta{...part, id: ''}, ToolDelta{...part, name: 'not offered'},
		ToolDelta{...part, arguments: ''}, ToolDelta{...part, sequence: -1},
		ToolDelta{...part, sequence: 300}, ToolDelta{...part, arguments: 'x'.repeat(4097)}] {
		if _ := argument_frame(read_worker, 'local', invalid) { assert false }
	}
}
