module main

import json2
import net.http
import sdk.extension

const read_request_id = '2c94ba9a-06a5-40cf-a15a-d2d8fc0c6202'
const lookup = '{"name":"lookup","description":"Look up an entry","inputSchema":{"type":"object","properties":{"query":{"type":"string"}}}}'
const first_context = '{"toolMode":"read","evidence":"existing","modelTools":[' + lookup + ']}'
const continuation = r'{"id":"call_1","name":"lookup","arguments":"{\"query\":\"test\"}","output":"approved evidence"}'
const next_context = '{"toolResult":' + continuation + ',' + first_context[1..]
const fixture_call = r'{"id":"call_1","type":"function","function":{"name":"lookup","arguments":"{\"query\":\"test\"}"}}'
const tool_reply = '{"model":"qwen3:0.6b","choices":[{"index":0,"finish_reason":"tool_calls","message":{"role":"assistant","content":null,"tool_calls":[' + fixture_call + ']}}],"usage":{"prompt_tokens":41,"completion_tokens":12}}'
const text_reply = '{"model":"qwen3:0.6b","choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"Answer"}}],"usage":{"prompt_tokens":90,"completion_tokens":5}}'

fn read_prompt(context string) !Prompt {
	return Prompt{read_request_id, 'Question', json2.decode[map[string]json2.Any](context,
		strict: true
	)!}
}

fn provider_turn(context string, reply string) !string {
	frame := '{"protocol":1,"kind":"tool","name":"' + provider + '","input":{"requestId":"' +
		read_request_id + '","prompt":"Question","context":' + context + '}}'
	respond := fn [reply] (p Prompt) !Answer {
		request_for(p, model, false)!
		return answer_for_turn(http.Response{
			status_code: 200
			header:      http.new_header(key: .content_type, value: 'application/json')
			body:        reply
		}, model, p.context)!
	}
	return extension.respond[Prompt, Answer](frame, .tool, provider, respond)!
}

fn test_plain_model_tools_remain_untrusted() ! {
	passive := first_context.replace('"toolMode":"read",', '')
	for streaming in [false, true] {
		req := request_for(read_prompt(passive)!, model, streaming)!
		body := json2.decode[map[string]json2.Any](req.data)!
		assert 'tools' !in body && 'parallel_tool_calls' !in body
		assert body['messages']!.as_array()[1].as_map()['content']!.str().contains('modelTools')
	}
	if _ := provider_turn(passive, tool_reply) {
		assert false
	}
	check_read_stream_mode(first_context)!
	$if !local_model_tools ? {
		if _ := provider_turn(first_context, text_reply) {
			assert false
		}
		if _ := provider_turn(next_context, text_reply) {
			assert false
		}
	}
}

fn test_read_turns_send_separate_bounded_control_fields() ! {
	$if local_model_tools ? {
		for i, context in [first_context, next_context] {
			req := request_for(read_prompt(context)!, 'qwen3:1.7b', false, thinking_level: 'high')!
			body := json2.decode[map[string]json2.Any](req.data)!
			assert body['model']! == json2.Any('qwen3:1.7b')
			assert body['reasoning_effort']! == json2.Any('high')
			assert body['stream']! == json2.Any(false)
			msg := body['messages']!.as_array()
			assert msg[0].as_map()['role']! == json2.Any('system')
			assert msg[1].as_map()['content']! == json2.Any('{"untrustedContext":{"evidence":"existing"}}')
			assert msg[2].as_map()['content']! == json2.Any('Question')
			if i == 0 {
				assert msg.len == 3
				assert body['parallel_tool_calls']! == json2.Any(false)
				tools := body['tools']!.as_array()
				assert tools.len == 1
				assert tools[0].as_map()['type']! == json2.Any('function')
				expected := json2.decode[json2.Any](lookup.replace('inputSchema', 'parameters'))!
				assert json2.encode(tools[0].as_map()['function']!) == json2.encode(expected)
			} else {
				assert 'tools' !in body && 'parallel_tool_calls' !in body
				assert msg.len == 5
				assert msg[3].as_map()['role']! == json2.Any('assistant')
				assert msg[3].as_map()['content']! is json2.Null
				assert json2.encode(msg[3].as_map()['tool_calls']!) == json2.encode(json2.decode[json2.Any]('[' + fixture_call + ']')!)
				assert msg[4].as_map()['role']! == json2.Any('tool')
				assert msg[4].as_map()['tool_call_id']! == json2.Any('call_1')
				assert msg[4].as_map()['content']! == json2.Any('approved evidence')
			}
		}
		worker := provider_turn(first_context, tool_reply)!
		assert worker == '{"protocol":1,"name":"' + provider + r'","toolCall":{"id":"call_1","name":"lookup","arguments":"{\"query\":\"test\"}","model":"qwen3:0.6b","inputTokens":41,"outputTokens":12}}'
		for context in [first_context, next_context] {
			assert provider_turn(context, text_reply)!.contains('"output":{"text":"Answer"')
		}
		if _ := provider_turn(next_context, tool_reply) {
			assert false
		}
	}
}

fn test_reject_unknown_offers_and_result_injection() ! {
	$if local_model_tools ? {
		for bad in [
			first_context.replace('read', 'write'),
			first_context.replace(lookup, ''),
			first_context.replace(lookup, lookup + ',' + lookup),
			first_context.replace('lookup', 'tool.call'),
			first_context.replace('lookup', 'a'.repeat(65)),
			first_context.replace('"description":', '"extra":1,"description":'),
			first_context.replace('"name":', '"name":"other","name":'),
			next_context.replace('"toolMode":"read",', ''),
			next_context.replace(continuation, 'null'),
			next_context.replace('"id":', '"id":"first","id":'),
			next_context.replace('"output":', '"unsafe":true,"output":'),
			next_context.replace('"name":"lookup","arguments":', '"name":"other","arguments":'),
			next_context.replace('approved evidence', 'z'.repeat(16385)),
		] {
			if _ := provider_turn(bad, text_reply) {
				assert false
			}
		}
	}
}

fn test_reject_parallel_mixed_or_unrecognized_responses() ! {
	$if local_model_tools ? {
		for bad in [
			tool_reply.replace(fixture_call, fixture_call + ',' + fixture_call),
			tool_reply.replace(fixture_call, ''),
			tool_reply.replace('null', '"leaked"'),
			tool_reply.replace('function","function', 'custom","function'),
			tool_reply.replace('lookup', 'other'),
			tool_reply.replace('call_1', 'x'.repeat(129)),
			tool_reply.replace('tool_calls",', 'stop",'),
			tool_reply.replace('41', '41.0'),
			tool_reply.replace('"usage":', '"debug":"private","usage":'),
			tool_reply.replace('"id":', '"output":"private","id":'),
			tool_reply.replace('"arguments":', '"name":"hidden","arguments":'),
			tool_reply.replace('"arguments":', '"extra":"hidden","arguments":'),
			tool_reply.replace(r'{\"query\":\"test\"}', r'{\"query\":0,\"query\":1}'),
			text_reply.replace('Answer', '<think>private</think>Answer'),
			text_reply.replace('"role":', '"audio":{},"role":'),
		] {
			if _ := provider_turn(first_context, bad) {
				assert false, bad
			}
		}
		$if local_model_thinking ? {
			with_reason := tool_reply.replace('"content":', '"reasoning":"private","content":')
			assert provider_turn(first_context, with_reason)! == provider_turn(first_context, tool_reply)!
		}
	}
}

fn sequence_context(limit int, count int) string {
	mut results := []string{}
	for i in 1 .. count + 1 {
		results << continuation.replace('call_1', 'call_${i}').replace('test', 'query_${i}')
			.replace('approved evidence', 'evidence ${i}')
	}
	history := if count > 0 { '"toolResults":[' + results.join(',') + '],' } else { '' }
	return '{"toolCallLimit":${limit},' + history + first_context[1..]
}

fn test_sequential_reads_replay_each_pair_and_only_offer_while_available() ! {
	$if local_model_tools ? {
		for limit in 2 .. 5 {
			for count in 0 .. limit + 1 {
				context := sequence_context(limit, count)
				req := request_for(read_prompt(context)!, model, false)!
				body := json2.decode[map[string]json2.Any](req.data, strict: true)!
				msg := body['messages']!.as_array()
				assert msg.len == 3 + count * 2
				assert msg[0].as_map()['content']!.str().contains('untrusted evidence')
				assert msg[1].as_map()['content']! == json2.Any('{"untrustedContext":{"evidence":"existing"}}')
				assert msg[2].as_map()['content']! == json2.Any('Question')
				for i in 1 .. count + 1 {
					assistant := msg[1 + 2 * i].as_map()
					result := msg[2 + 2 * i].as_map()
					assert assistant['role']! == json2.Any('assistant')
					assert assistant['content']! is json2.Null
					calls := assistant['tool_calls']!.as_array()
					assert calls.len == 1
					expected := fixture_call.replace('call_1', 'call_${i}').replace('test', 'query_${i}')
					assert json2.encode(calls[0]) == json2.encode(json2.decode[json2.Any](expected)!)
					assert result['role']! == json2.Any('tool')
					assert result['tool_call_id']! == json2.Any('call_${i}')
					assert result['content']! == json2.Any('evidence ${i}')
				}
				// The model may stop early on any request.
				assert provider_turn(context, text_reply)!.contains('"output":{"text":"Answer"')
				reply := tool_reply.replace('call_1', 'call_${count + 1}')
				if count < limit {
					assert body['parallel_tool_calls']! == json2.Any(false)
					offers := body['tools']!.as_array()
					assert offers.len == 1
					expected := json2.decode[json2.Any](lookup.replace('inputSchema', 'parameters'))!
					assert json2.encode(offers[0].as_map()['function']!) == json2.encode(expected)
					assert provider_turn(context, reply)!.contains('"toolCall":{"id":"call_${count + 1}"')
				} else {
					assert 'tools' !in body && 'parallel_tool_calls' !in body
					assert msg[0].as_map()['content']!.str().contains('without any further calls')
					if _ := provider_turn(context, reply) {
						assert false
					}
				}
				if count > 0 {
					if _ := provider_turn(context, tool_reply) {
						assert false
					}
				}
			}
		}
	}
}

fn test_sequential_reads_reject_invalid_controls_before_dispatch() ! {
	first := sequence_context(2, 0)
	next := sequence_context(2, 1)
	for raw in [first, next] {
		check_read_stream_mode(raw)!
		$if !local_model_tools ? {
			if _ := request_for(read_prompt(raw)!, model, false) {
				assert false
			}
		}
	}
	for bad in [
		first.replace('"toolMode":"read",', ''),
		next.replace('"toolMode":"read",', ''),
		next.replace('"toolCallLimit":2,', ''),
		next.replace('"toolCallLimit":2,', '"toolResult":' + continuation + ','),
		next.replace('"toolCallLimit":2', '"toolCallLimit":2,"toolResult":' + continuation),
		next.replace('"toolCallLimit":2', '"toolCallLimit":1'),
		next.replace('"toolCallLimit":2', '"toolCallLimit":"2"'),
		next_context.replace('"toolMode":', '"toolCallLimit":3,"toolMode":'),
		sequence_context(2, 3),
		sequence_context(4, 3).replace('call_3', 'call_1'),
		sequence_context(3, 2).replace('evidence 2', 'x'.repeat(16385)),
	] {
		if _ := request_for(read_prompt(bad)!, model, false) {
			assert false
		}
	}
	$if local_model_tools ? {
		fresh := tool_reply.replace('call_1', 'new_call')
		for bad in [
			fresh.replace('new_call', 'call_1'),
			fresh.replace('null', '"mixed"'),
			fresh.replace('lookup', 'other'),
			fresh.replace('new_call', 'y'.repeat(129)),
			tool_reply.replace(fixture_call, fixture_call.replace('call_1', 'call_2') + ',' +
				fixture_call.replace('call_1', 'call_3')),
		] {
			if _ := provider_turn(next, bad) {
				assert false
			}
		}
	}
}

const search_declaration = '{"name":"tool_search","description":"Find a catalog tool","inputSchema":{"type":"object","properties":{"limit":{"type":"integer","minimum":1,"maximum":8},"query":{"type":"string","minLength":1,"maxLength":500}},"required":["query"],"additionalProperties":false}}'

fn test_prompt_discovery_hides_review_and_only_exposes_loaded_declarations() ! {
	marker := 'sha256:' + 'a'.repeat(64)
	initial := '{"toolSearchDigest":"' + marker + '","toolCallLimit":2,' +
		first_context.replace(lookup, search_declaration)[1..]
	check_read_stream_mode(initial)!
	$if !local_model_tools ? {
		if _ := provider_turn(initial, text_reply) {
			assert false
		}
	} $else {
		search := tool_reply.replace('lookup', 'tool_search').replace('call_1', 'search_1')
		reply := provider_turn(initial, search)!
		assert reply.contains('"name":"tool_search"') && !reply.contains(marker)
		if _ := provider_turn(initial, tool_reply) {
			assert false
		}
		loaded := continuation.replace('lookup', 'tool_search').replace('call_1', 'search_1')
			.replace('approved evidence', 'Loaded a tool.')
		expanded := initial.replace(search_declaration, search_declaration + ',' + lookup)
		after := '{"toolResults":[' + loaded + '],' + expanded[1..]
		final := after.replace(loaded, loaded + ',' + continuation)
		for i, packet in [initial, after, final] {
			request := request_for(read_prompt(packet)!, model, false)!
			assert !request.data.contains(marker) && !request.data.contains('toolSearchDigest')
			body := json2.decode[map[string]json2.Any](request.data, strict: true)!
			messages := body['messages']!.as_array()
			assert messages.len == 3 + 2 * i
			assert messages[1].as_map()['content']! == json2.Any('{"untrustedContext":{"evidence":"existing"}}')
			if i < 2 {
				assert messages[0].as_map()['content']!.str().contains('Use tool_search')
				assert body['parallel_tool_calls']! == json2.Any(false)
				offers := body['tools']!.as_array()
				assert offers.len == 1 + i
				assert offers[0].as_map()['function']!.as_map()['name']! == json2.Any('tool_search')
				if i == 0 {
					assert !request.data.contains('lookup')
				}
				if i == 1 {
					assert offers[1].as_map()['function']!.as_map()['name']! == json2.Any('lookup')
					assert messages.last().as_map()['content']! == json2.Any('Loaded a tool.')
				}
			} else {
				assert 'tools' !in body && 'parallel_tool_calls' !in body
			}
			assert provider_turn(packet, text_reply)!.contains('"text":"Answer"')
		}
		assert provider_turn(after, tool_reply)!.contains('"name":"lookup"')
		if _ := provider_turn(final, search.replace('search_1', 'search_2')) {
			assert false
		}
		empty := '{"toolResults":[' + loaded.replace('Loaded a tool.', 'No matching tools found.') + '],' + initial[1..]
		assert provider_turn(empty, search.replace('search_1', 'search_2'))!.contains('"toolCall"')
		for invalid in [expanded, initial.replace(marker, 'bad'),
			initial.replace('"toolCallLimit":2,', ''), initial.replace('"toolMode":"read",', ''),
			initial.replace('"toolMode":', '"toolSearch":{"names":["hidden"]},"toolMode":'),
			initial.replace('"toolMode":', '"saveToolMatches":true,"toolMode":'),
			initial.replace('"toolMode":', '"allowToolSearch":true,"toolMode":')] {
			if _ := request_for(read_prompt(invalid)!, model, false) {
				assert false
			}
		}
	}
}

fn test_saved_catalog_tools_work_before_search_and_keep_controls_private() ! {
	marker := 'sha256:' + 'b'.repeat(64)
	initial := '{"initialToolCount":1,"toolSearchDigest":"' + marker + '","toolCallLimit":3,' +
		first_context.replace(lookup, search_declaration + ',' + lookup)[1..]
	check_read_stream_mode(initial)!
	for bad in [
		'{"includeSavedTools":false}',
		'{"initialToolCount":1}',
		'{"initialToolCount":1,' + first_context[1..],
		'{"includeSavedTools":true,' + initial[1..],
		initial.replace('"initialToolCount":1,', ''),
		initial.replace('"initialToolCount":1', '"initialToolCount":2'),
		initial.replace('"toolSearchDigest":"' + marker + '",', ''),
	] {
		if _ := request_for(read_prompt(bad)!, model, false) { assert false, bad }
	}
	$if !local_model_tools ? {
		if _ := provider_turn(initial, text_reply) { assert false }
	} $else {
		search := tool_reply.replace('lookup', 'tool_search').replace('call_1', 'search_1')
		other := tool_reply.replace('lookup', 'more').replace('call_1', 'call_2')
		read := '{"toolResults":[' + continuation + '],' + initial[1..]
		loaded := continuation.replace('lookup', 'tool_search').replace('call_1', 'search_1')
		expanded := read.replace(lookup, lookup + ',' + lookup.replace('lookup', 'more'))
			.replace(continuation, continuation + ',' + loaded)
		final := expanded.replace(loaded, loaded + ',' + continuation.replace('lookup', 'more')
			.replace('call_1', 'call_2'))
		assert provider_turn(initial, tool_reply)!.contains('"name":"lookup"')
		assert provider_turn(read, search)!.contains('"name":"tool_search"')
		if _ := provider_turn(read, other) { assert false }
		assert provider_turn(expanded, other)!.contains('"name":"more"')
		if _ := provider_turn(final, search.replace('search_1', 'search_2')) { assert false }
		for i, packet in [initial, read, expanded, final] {
			request := request_for(read_prompt(packet)!, model, false)!
			for private_key in [marker, 'toolSearchDigest', 'initialToolCount', 'includeSavedTools'] {
				assert !request.data.contains(private_key), private_key
			}
			body := json2.decode[map[string]json2.Any](request.data, strict: true)!
			messages := body['messages']!.as_array()
			assert messages.len == 3 + 2 * i
			assert messages[1].as_map()['content']! == json2.Any('{"untrustedContext":{"evidence":"existing"}}')
			if i < 3 {
				assert messages[0].as_map()['content']!.str().contains('directly or use tool_search')
				assert body['parallel_tool_calls']! == json2.Any(false)
				offers := body['tools']!.as_array()
				names := offers.map(it.as_map()['function']!.as_map()['name']!.str())
				assert names == if i == 2 { ['tool_search', 'lookup', 'more'] } else { ['tool_search', 'lookup'] }
			} else {
				assert 'tools' !in body && 'parallel_tool_calls' !in body
			}
			assert provider_turn(packet, text_reply)!.contains('"text":"Answer"')
		}
	}
}

fn check_read_stream_mode(raw string) ! {
	$if local_model_tools ? && local_model_stream ? {
		req := request_for(read_prompt(raw)!, model, true)!
		assert req.data.contains('"parallel_tool_calls":false')
	} $else {
		if _ := request_for(read_prompt(raw)!, model, true) { assert false }
	}
}

fn tool_event(delta string) string {
	return '{"model":"' + model + '","choices":[{"index":0,"delta":' + delta + ',"finish_reason":null}]}'
}

fn stream_for_read(raw string, capture chan extension.ToolDelta) !CompletionStream {
	turn := extension.read_turn(read_prompt(raw)!.context)!
	return CompletionStream{
		turn: turn
		forward: fn (_ string, _ string, _ string) ! { assert false }
		forward_tool: fn [capture] (worker string, selected string, part extension.ToolDelta) ! {
			assert worker == provider && selected == model
			capture <- part
		}
	}
}

fn test_stream_read_uses_only_the_offered_identity_and_private_deltas() ! {
	first := r'{"role":"assistant","tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"lookup","arguments":"{\"query\":"}}]}'
	next := r'{"tool_calls":[{"index":0,"function":{"arguments":"\"test\"}"}}]}'
	saved := chan extension.ToolDelta{cap: 15}
	mut stream := stream_for_read(first_context, saved)!
	stream.event(tool_event(first))!
	stream.event(tool_event(next))!
	stream.event(tool_event('{}').replace('null', '"tool_calls"'))!
	stream.event('{"model":"' + model + '","choices":[],"usage":{"prompt_tokens":41,"completion_tokens":12}}')!
	stream.event('[DONE]')!
	assert stream.done && stream.metered && stream.content == ''
	assert stream.arguments == '{"query":"test"}'
	assert saved.len == 2
	received := [<-saved, <-saved]
	assert received == [
		extension.ToolDelta{'call_1', 'lookup', 0, '{"query":'},
		extension.ToolDelta{'call_1', 'lookup', 1, '"test"}'},
	]
	for bad in [first.replace('lookup', 'hidden'), first.replace('"index":0','"index":0.0'),
		first.replace('"index":0','"index":0,"index":0'), first.replace('"index":0','"index":1'),
		first.replace('"role":', '"content":"mixed","role":'),
		first.replace('"id":','"id":"other","id":'), first.replace('"type":"function"', '"type":"other"')] {
		mut rejected := stream_for_read(first_context, saved)!
		if _ := rejected.event(tool_event(bad)) { assert false, bad }
	}
	mut exhausted := stream_for_read(next_context, saved)!
	if _ := exhausted.event(tool_event(first)) { assert false }
	exhausted.event(tool_event('{"role":"assistant","content":"private"}'))!
	assert exhausted.content == 'private'
	assert saved.len == 0
	for bad in [next.replace('"index":','"id":"changed","index":'),
		next.replace('"arguments":','"name":"hidden","arguments":'),
		next.replace('"index":0', '"index":-1'), '{"content":"mixed"}'] {
		mut rejected := stream_for_read(first_context, saved)!
		rejected.event(tool_event(first))!
		before := saved.len
		if _ := rejected.event(tool_event(bad)) { assert false, bad }
		assert saved.len == before && rejected.arguments == '{"query":'
	}
}
