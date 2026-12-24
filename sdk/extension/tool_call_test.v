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
