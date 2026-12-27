module main

import json2
import sdk.extension

fn read_mode(context map[string]json2.Any, streaming bool) !extension.ReadTurn {
	if 'toolMode' !in context && 'toolResult' !in context && 'toolResults' !in context
		&& 'toolCallLimit' !in context && 'toolSearchDigest' !in context
		&& 'initialToolCount' !in context && 'includeSavedTools' !in context
		&& 'allowToolSearch' !in context && 'toolSearch' !in context && 'saveToolMatches' !in context {
		return extension.ReadTurn{}
	}
	$if local_model_tools ? {
		if !streaming { return extension.read_turn(context)! }
		$if local_model_stream ? { return extension.read_turn(context)! }
	}
	return error('Unsupported tool mode')
}

// Replay each completed read as an assistant call followed by its tool
// response. Only the remaining budget can enable a new offer.
fn read_body(chat Chat, turn extension.ReadTurn) !string {
	mut request := json2.decode[map[string]json2.Any](json2.encode(chat), strict: true)!
	mut turns := request['messages']!.as_array().clone()
	for result in turn.results {
		call := json2.Any({
			'id':       json2.Any(result.id)
			'type':     'function'
			'function': json2.Any({
				'name':      json2.Any(result.name)
				'arguments': result.arguments
			})
		})
		turns << json2.Any({
			'role':       json2.Any('assistant')
			'content':    json2.null
			'tool_calls': [call]
		})
		turns << json2.Any({
			'role':         json2.Any('tool')
			'tool_call_id': result.id
			'content':      result.output
		})
	}
	request['messages'] = turns
	if turn.results.len < turn.limit {
		mut tools := []json2.Any{cap: turn.tools.len}
		for offer in turn.tools {
			tools << json2.Any({
				'type':     json2.Any('function')
				'function': json2.Any({
					'name':        json2.Any(offer.name)
					'description': offer.description
					'parameters':  offer.schema
				})
			})
		}
		request['tools'] = tools
		request['parallel_tool_calls'] = false
	}
	return json2.encode(request)
}

fn check_read_fields(data map[string]json2.Any, choice map[string]json2.Any, message map[string]json2.Any) ! {
	if data.keys().any(it !in ['id', 'model', 'object', 'created', 'choices', 'usage', 'service_tier',
		'system_fingerprint'])
		|| data['usage']!.as_map().keys().any(it !in ['prompt_tokens', 'completion_tokens',
			'total_tokens', 'prompt_tokens_details', 'completion_tokens_details'])
		|| choice.keys().any(it !in ['index', 'finish_reason', 'message', 'logprobs'])
		|| message['role']! != json2.Any('assistant') {
		return error('Unexpected provider response fields')
	}
	for field, value in message {
		if field in ['role', 'content', 'tool_calls'] { continue }
		if field in ['refusal', 'function_call'] && value is json2.Null { continue }
		$if local_model_thinking ? {
			if field in ['thinking', 'reasoning', 'reasoning_content']
				&& (value is string || value is json2.Null) {
				continue
			}
		}
		return error('Unexpected assistant output')
	}
}

// The SDK serializes only a validated proposal, never a raw provider frame.
fn proposal(message map[string]json2.Any, selected string, usage map[string]json2.Any, turn extension.ReadTurn) !Answer {
	if message['tool_calls']! !is []json2.Any {
		return error('Unexpected tool call')
	}
	if content := message['content'] {
		if content !is json2.Null && content != json2.Any('') {
			return error('Mixed tool and text response')
		}
	}
	calls := message['tool_calls']!.as_array()
	if calls.len != 1 || calls[0] !is map[string]json2.Any {
		return error('Expected one tool call')
	}
	call := calls[0].as_map()
	if call.len != 3 || call['id']! !is string || call['type']! != json2.Any('function')
		|| call['function']! !is map[string]json2.Any {
		return error('Invalid function call')
	}
	function := call['function']!.as_map()
	if function.len != 2 || function['name']! !is string || function['arguments']! !is string {
		return error('Invalid function')
	}
	name := function['name']!.str()
	id := call['id']!.str()
	if !turn.allows(id, name) { return error('Unexpected tool call') }
	return extension.model_tool_call(id, name, function['arguments']!.str(),
		selected, count(usage['prompt_tokens']!)!, count(usage['completion_tokens']!)!)
}
