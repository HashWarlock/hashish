module main

import json2
import net
import net.http
import sdk.extension
import time

const stream_head = 'HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nTransfer-Encoding: chunked\r\n\r\n'
const first_event = 'data: {"model":"qwen3:0.6b","choices":[{"index":0,"delta":{"role":"assistant","content":"First 🌅"},"finish_reason":null}]}\n\n'
const next_event = 'data: {"model":"qwen3:0.6b","choices":[{"index":0,"delta":{"content":" second."},"finish_reason":null}],"usage":null}\n\n'
const stop_event = 'data: {"model":"qwen3:0.6b","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\n'
const usage_event = 'data: {"model":"qwen3:0.6b","choices":[],"usage":{"prompt_tokens":11,"completion_tokens":2}}\n\n'
const end_event = 'data: [DONE]\n\n'
const complete_stream = first_event + next_event + stop_event + usage_event + end_event

fn test_stream_request_keeps_fixed_model_and_network_limits() ! {
	id := 'd7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6'
	request := request_for(Prompt{id, 'Test', {}}, model, true)!
	assert request.url == 'http://127.0.0.1:' + port.str() + '/v1/chat/completions'
	assert (request.header.get(.accept) or { '' }) == 'text/event-stream'
	assert (request.header.get_custom('Idempotency-Key') or { '' }) == id
	assert !request.allow_redirect && request.max_retries == 0 && request.disable_connection_reuse
	assert request.stop_receiving_limit == wire_limit && request.stop_copying_limit == body_limit + 1
	assert request.read_timeout == 55 * time.second
	body := json2.decode[map[string]json2.Any](request.data, strict: true)!
	assert body.len == 5 && body['stream']! == json2.Any(true) && body['model']! == json2.Any(model)
	assert body['stream_options']!.as_map()['include_usage']! == json2.Any(true)
}

struct Updates {
mut:
	items []string
}

fn test_private_reasoning_deltas_never_become_answers_or_previews() ! {
	for field in ['reasoning', 'reasoning_content', 'thinking'] {
		mut updates := &Updates{}
		mut stream := CompletionStream{
			separate_reasoning: true
			forward: fn [mut updates] (_ string, _ string, fragment string) ! { updates.items << fragment }
		}
		hidden := '"' + field + '":"private-detail"'
		start := first_event.replace('"content":"First 🌅"', hidden)
		stream.wire(stream_head.bytes(), u64(stream_head.len))!
		stream.body(start.bytes(), 200)!
		assert updates.items.len == 0 && stream.content == '' && stream.deltas == 0
		body := next_event.replace('"content":', hidden + ',"content":') + stop_event + usage_event + end_event
		stream.body(body.bytes(), 200)!
		assert updates.items == [' second.']
		assert stream.finish()!.text == ' second.'
		assert !json2.encode(stream.finish()!).contains('private-detail')
	}
	for invalid in [first_event.replace('"content":', '"reasoning":{},"content":'),
		first_event.replace('First 🌅', '<Thi') + next_event.replace(' second.', 'nk>private-detail'),
		first_event.replace('"content":"First 🌅"', '"thinking":"private-detail"') +
		stop_event.replace('"stop"', '"length"') + usage_event.replace('tokens":2', 'tokens":0')] {
		mut stream := CompletionStream{
			separate_reasoning: true
			forward: fn (_ string, _ string, fragment string) ! { assert !fragment.contains('private-detail') }
		}
		stream.wire(stream_head.bytes(), u64(stream_head.len))!
		if _ := stream.body(invalid.bytes(), 200) { assert false }
	}
}

fn test_receive_fragments_split_inside_utf8_crlf_and_json() ! {
	mut updates := &Updates{}
	mut stream := CompletionStream{
		forward: fn [mut updates] (name string, selected string, fragment string) ! {
			assert name == provider && selected == model
			updates.items << fragment
		}
	}
	for i, b in stream_head { stream.wire([b], u64(i + 1))! }
	for b in first_event.replace('\n', '\r\n') { stream.body([b], 200)! }
	assert updates.items == ['First 🌅']
	if _ := stream.finish() { assert false, 'Partial text was accepted as a response' }
	stream.body((': heartbeat\r\n\r\n' + next_event + stop_event + usage_event + end_event).bytes(), 200)!
	assert updates.items == ['First 🌅', ' second.']
	reason := $if local_model_finish ? { 'stop' } $else { '' }
	assert stream.finish()! == Answer{'First 🌅 second.', model, 11, 2, reason}
}

fn discard(_ string, _ string, _ string) ! {}

fn test_terminal_stream_error_cannot_publish_text_or_override_a_finished_answer() ! {
	marker := 'event: error\r\n'
	body := 'data: {"error":{"message":"private-fixture Server error"}}\r\n\r\n'
	for prefix in ['', first_event] {
		mut updates := &Updates{}
		mut stream := CompletionStream{
			forward: fn [mut updates] (_ string, _ string, fragment string) ! { updates.items << fragment }
		}
		stream.wire(stream_head.bytes(), u64(stream_head.len))!
		for ch in prefix + marker + body + end_event {
			stream.body([ch], 200)!
		}
		assert stream.failure != none
		assert updates.items == if prefix == '' { []string{} } else { ['First 🌅'] }
		assert stream.content == if prefix == '' { '' } else { 'First 🌅' }
		if _ := stream.finish() {
			assert false
		} else {
			assert err.msg() == 'Model request failed'
		}
	}
	for source in [marker + first_event, marker + '\n', marker + marker + body,
		first_event + stop_event + body, first_event + stop_event + usage_event + body,
		body + first_event, body + body, body + end_event + end_event] {
		if _ := read_stream(stream_head, 200, source) { assert false }
	}
	// The same diagnostic inside a valid answer stays ordinary assistant text.
	ordinary := complete_stream.replace('First 🌅', 'Network error')
	assert read_stream(stream_head, 200, ordinary)!.text == 'Network error second.'
}

fn read_stream(head string, status int, raw string) !Answer {
	mut stream := CompletionStream{forward: discard}
	stream.wire((head + raw).bytes(), u64(head.len + raw.len))!
	stream.body(raw.bytes(), status)!
	return stream.finish()!
}

fn test_stream_rejects_invalid_headers_status_or_length_before_progress() ! {
	for bad in [
		stream_head.replace('200', '201'),
		stream_head.replace('200', '301'),
		stream_head.replace('200', '401'),
		stream_head.replace('200', '503'),
		stream_head.replace('text/event-stream', 'application/json'),
		stream_head.replace('utf-8', 'utf-16'),
		stream_head.replace('Content-Type:', 'Content-Type: text/event-stream\r\nContent-Type:'),
		stream_head.replace('Content-Type:', 'Content-Type :'),
		stream_head.replace('Transfer-Encoding:', 'Content-Encoding: gzip\r\nTransfer-Encoding:'),
		stream_head.replace('Transfer-Encoding:', 'Content-Length: 12\r\nTransfer-Encoding:'),
		stream_head.replace('chunked', 'gzip, chunked'),
		stream_head.replace('Transfer-Encoding: chunked', 'Content-Length: 65537'),
		stream_head.replace('Transfer-Encoding: chunked', 'Content-Length: 1'),
		stream_head.replace('Transfer-Encoding: chunked', 'Content-Length: x'),
		stream_head.replace('200 OK', '200 OK\r\nX: ' + 'x'.repeat(16384)),
		stream_head.replace('200 OK', '200 OK\nX: x'),
		'',
	] {
		mut stream := CompletionStream{
			forward: fn (_ string, _ string, _ string) ! {
				assert false, 'Offered a preview with invalid headers'
			}
		}
		stream.wire(bad.bytes(), u64(bad.len)) or { continue }
		stream.body(first_event.bytes(), 200) or { continue }
		assert false, 'Accepted malformed stream headers'
	}
	if _ := read_stream(stream_head, 401, complete_stream) { assert false }
	if _ := read_stream(stream_head, 200, ' '.repeat(wire_limit)) { assert false }
	if _ := read_stream(stream_head, 200, ' '.repeat(body_limit + 1)) { assert false }
	length := stream_head.replace('Transfer-Encoding: chunked', 'Content-Length: ' + complete_stream.len.str())
	assert read_stream(length, 200, complete_stream)!.text == 'First 🌅 second.'
	if _ := read_stream(length, 200, complete_stream.replace('First', 'F')) { assert false }
}

fn test_stream_requires_one_complete_assistant_reply_and_token_accounting() ! {
	for bad in [
		'',
		first_event,
		first_event + end_event,
		complete_stream.replace(stop_event, ''),
		complete_stream.replace(usage_event, ''),
		complete_stream.replace(end_event, ''),
		complete_stream.replace(end_event, 'data: [DONE]\n'),
		complete_stream + 'x',
		complete_stream + first_event,
		first_event + usage_event + stop_event + end_event,
		first_event + stop_event + next_event + usage_event + end_event,
		complete_stream.replace('data: {', 'event: message\ndata: {'),
		complete_stream.replace('data: {', 'data: {}\ndata: {'),
		complete_stream.replace('data: {', 'data: {"error":null,'),
		complete_stream.replace('data: {', 'data: {"model":"other",'),
		complete_stream.replace('data: {', 'data: {"m\\u006fdel":"other",'),
		complete_stream.replace(model, 'other-model'),
		complete_stream.replace('"index":0', '"index":1'),
		complete_stream.replace('"index":0', '"index":"0"'),
		complete_stream.replace('choices":[', 'choices":[{},'),
		complete_stream.replace('"role":"assistant",', ''),
		complete_stream.replace('"assistant"', '"user"'),
		complete_stream.replace('"content":', '"tool_calls":[{}],"content":'),
		complete_stream.replace('"content":', '"function_call":{},"content":'),
		complete_stream.replace('"content":', '"refusal":"no","content":'),
		complete_stream.replace('"content":', '"content":"other","content":'),
		complete_stream.replace('First', '\xff'),
		complete_stream.replace('First', '\\u0000'),
		complete_stream.replace('First', '\\u007f'),
		complete_stream.replace('First', 'a'.repeat(4097)),
		complete_stream.replace('"First 🌅"', 'true'),
		complete_stream.replace('"stop"', '"content_filter"'),
		complete_stream.replace('11', '-1'),
		complete_stream.replace('11', '1.25'),
		complete_stream.replace('11', '10000001'),
		complete_stream.replace('11', '"11"'),
		complete_stream.replace('11', 'true'),
		complete_stream.replace('completion_tokens', 'other'),
	] {
		if _ := read_stream(stream_head, 200, bad) {
			assert false, 'Unexpectedly accepted ' + bad.limit(180)
		}
	}
	combined := stop_event.replace('}]}', '}],"usage":{"prompt_tokens":0,"completion_tokens":0}}')
	single := first_event.replace('First 🌅', '🌅'.repeat(1024)) + combined + end_event
	assert read_stream(stream_head, 200, single)!.text.len == 4096
	allowed := first_event + next_event.repeat(299) + stop_event + usage_event + end_event
	assert read_stream(stream_head, 200, allowed)!.text.starts_with('First')
	if _ := read_stream(stream_head, 200, first_event + allowed) { assert false }
}

fn test_preview_failure_stops_consuming_stream() ! {
	mut stream := CompletionStream{
		forward: fn (_ string, _ string, _ string) ! { return error('Preview denied') }
	}
	stream.wire(stream_head.bytes(), u64(stream_head.len))!
	stream.body(complete_stream.bytes(), 200) or {
		assert err.msg() == 'Preview denied'
		assert !stream.done && !stream.metered
		return
	}
	assert false, 'Expected preview failure'
}

const worker_request = '{"protocol":1,"kind":"tool","name":"' + provider + '","input":{"requestId":"d7f72a44-a6f0-4c0b-a7e8-ac25c182d0c6","prompt":"Fixture","context":{}}}'
const interrupted_reply = '{"protocol":1,"name":"' + provider + '","failure":{"interrupted":true}}'

fn test_stream_finish_reply_and_previews_follow_the_worker_build() ! {
	first := first_event.replace('First 🌅', 'Answer')
	length := stop_event.replace('"stop"', '"length"')
	zero := usage_event.replace('tokens":2', 'tokens":0')
	inline := first.replace('null', '"length"').replace('}]}', '}],"usage":{"prompt_tokens":11,"completion_tokens":2}}')
	for i, body in [
		first + stop_event + usage_event + end_event,
		first + length + usage_event + end_event,
		inline + end_event,
		first.replace(',"content":"Answer"', '') + length + zero + end_event,
		first.replace('"Answer"', 'null') + length + zero + end_event,
		inline.replace('"Answer"', '""').replace('tokens":2', 'tokens":0') + end_event,
	] {
		mut previews := &Updates{}
		run := fn [mut previews, body] (_ Prompt) !Answer {
			mut stream := CompletionStream{
				forward: fn [mut previews] (_ string, _ string, fragment string) ! {
					previews.items << fragment
				}
			}
			stream.wire(stream_head.bytes(), u64(stream_head.len))!
			for b in body { stream.body([b], 200)! }
			return stream.finish()!
		}
		mut finish := ''
		$if local_model_finish ? {
			finish = if i == 0 { ',"stopReason":"stop"' } else { ',"stopReason":"length"' }
		} $else {
			if i != 0 {
				if _ := extension.respond[Prompt, Answer](worker_request, .tool, provider, run) {
					assert false, 'Legacy stream accepted a length cutoff'
				}
				continue
			}
		}
		reply := extension.respond[Prompt, Answer](worker_request, .tool, provider, run)!
		expected := if i < 3 { 'Answer' } else { '' }
		tokens := if i < 3 { '2' } else { '0' }
		assert previews.items == if i < 3 { ['Answer'] } else { []string{} }
		assert reply == '{"protocol":1,"name":"' + provider + '","output":{"text":"' + expected +
			'","model":"qwen3:0.6b","inputTokens":11,"outputTokens":' + tokens + finish + '}}'
	}
}

fn test_empty_length_stream_still_requires_role_usage_and_done_in_order() ! {
	first := first_event.replace('"First 🌅"', 'null')
	length := stop_event.replace('"stop"', '"length"')
	zero := usage_event.replace('tokens":2', 'tokens":0')
	empty := first + length + zero + end_event
	for invalid in [
		empty.replace('"length"', '"stop"'),
		empty.replace('"length"', '"stop","finish_reason":"length"'),
		empty.replace('"role":"assistant",', ''),
		empty.replace('"assistant"', '"user"'),
		empty.replace('"content":null', '"content":" "'),
		empty.replace('"content":null', '"refusal":"denied"'),
		empty.replace('"content":null', '"tool_calls":[{}]'),
		empty.replace('"content":null', '"function_call":{}'),
		empty.replace('"content":null', '"audio":{}'),
		empty.replace('"content":null', '"reasoning":"hidden"'),
		empty.replace(zero, usage_event),
		empty.replace('tokens":0', 'tokens":"0"'),
		empty.replace('tokens":0', 'tokens":1e-999'),
		empty.replace('tokens":0', 'tokens":0.0'),
		empty.replace('tokens":0', 'tokens":0e1'),
		empty.replace('tokens":11', 'tokens":11.0000000000000001'),
		empty.replace('"index":0', '"index":1e-999'),
		empty.replace('prompt_tokens', 'other'),
		empty.replace('completion_tokens', 'other'),
		empty.replace(first, ''),
		empty.replace(length, ''),
		empty.replace(length, length + first_event),
		empty.replace(length, length + stop_event),
		empty.replace(zero, ''),
		empty.replace(zero, zero + zero),
		empty.replace(end_event, ''),
		empty + end_event,
		first + zero + length + end_event,
	] {
		if _ := read_stream(stream_head, 200, invalid) { assert false, 'Invalid length stream accepted' }
	}
}

fn test_status_is_verified_across_any_header_split_before_streaming() ! {
	for status in ['400', '429', '503', '599'] {
		raw := 'HTTP/1.1 ' + status + ' fixture\r\nX-Trace: secret\r\nContent-Type: text/event-stream\r\n\r\n' + first_event
		for split in 0 .. (raw.index('\r\n\r\n') or { return error('Missing separator') }) + 5 {
			run := fn [raw, split] (_ Prompt) !Answer {
				mut stream := CompletionStream{
					forward: fn (_ string, _ string, _ string) ! { assert false, 'Previewed an error body' }
				}
				stream.wire(raw[..split].bytes(),u64(split))!
				stream.wire(raw[split..].bytes(),u64(raw.len))!
				stream.body(first_event.bytes(),200)!
				return stream.finish()!
			}
			reply := extension.respond[Prompt, Answer](worker_request, .tool, provider, run)!
			assert reply == '{"protocol":1,"name":"' + provider + '","failure":{"httpStatus":' + status + '}}'
		}
	}
	for invalid in ['401x', '40.', '4000', '39x', '300', '600', '503\nBody: fake'] {
		run := fn [invalid] (_ Prompt) !Answer {
			return read_stream(stream_head.replace('200', invalid), 200, complete_stream)!
		}
		if _ := extension.respond[Prompt, Answer](worker_request, .tool, provider, run) {
			assert false, 'Invalid HTTP status made it through to the host'
		}
	}
}

fn test_known_interruptions_are_distinct_from_broken_frames() ! {
	for code in [net.err_connect_failed.code(), net.err_timed_out_code, net.err_connect_timed_out.code(),
		net.err_connection_refused.code()] {
		run := fn [code] (_ Prompt) !Answer {
			return ProviderHead{}.transport_error(error_with_code('fixture details', code))
		}
		assert extension.respond[Prompt, Answer](worker_request, .tool, provider, run)! == interrupted_reply
	}
	// A fully validated usage event remains attributable when the final
	// stream marker is missing. An earlier cutoff has no known counts.
	missing_end := fn (_ Prompt) !Answer {
		return read_stream(stream_head, 200, complete_stream.replace(end_event, ''))!
	}
	metered := extension.respond[Prompt, Answer](worker_request, .tool, provider, missing_end)!
	assert metered == interrupted_reply.replace('"interrupted":true',
		'"interrupted":true,"usage":{"inputTokens":11,"model":"' + model + '","outputTokens":2}')
	for cutoff in [first_event, first_event + next_event] {
		run := fn [cutoff] (_ Prompt) !Answer {
			return read_stream(stream_head, 200, cutoff)!
		}
		assert extension.respond[Prompt, Answer](worker_request, .tool, provider, run)! == interrupted_reply
	}
	for invalid in ['', first_event + 'data: bad', first_event + 'data: {}\n\n',
		first_event + 'data: {"httpStatus":503}\n\n', first_event + end_event,
		first_event + 'data: {"httpStatus":400,"contextOverflow":true}\n\n',
		complete_stream.replace('"stop"', '"content_filter"'), complete_stream.replace(usage_event, ''),
		complete_stream.replace('11', '-1'), complete_stream + 'garbage'] {
		run := fn [invalid] (_ Prompt) !Answer {
			return read_stream(stream_head, 200, invalid) or { return ProviderHead{}.transport_error(err) }
		}
		if _ := extension.respond[Prompt, Answer](worker_request, .tool, provider, run) {
			assert false, 'A content error became a transport interruption'
		}
	}
}

fn test_stream_checks_complete_chunked_error_without_forwarding_fragments() ! {
	for i, body in [
		'{"error":{"type":"overloaded","message":"Monthly usage limit reached"}}',
		first_event + 'quota exceeded',
		'{"error":{"type":"overloaded","message":"Rate limit exceeded"}}',
		'{"error":{"type":"context_length_exceeded","message":"private"}}',
		'{"error":{"type":"context_length_exceeded","message":"quota exceeded"}}',
	] {
		run := fn [i, body] (_ Prompt) !Answer {
			mut stream := CompletionStream{
				forward: fn (_ string, _ string, _ string) ! { assert false, 'Previewed an HTTP error' }
			}
			media := if i == 1 { 'text/plain' } else { 'application/json' }
			mut raw := 'HTTP/1.1 503 Busy\r\nContent-Type: ' + media + '\r\nTransfer-Encoding: chunked\r\n\r\n'
			for byte in body { raw += '1\r\n' + byte.ascii_str() + '\r\n' }
			raw += '0\r\n\r\n'
			response := http.parse_response(raw)!
			assert response.body == body
			for index, byte in raw { stream.wire([byte], u64(index + 1))! }
			for byte in response.body { stream.body([byte], response.status_code)! }
			assert stream.received == body.len && stream.line.len == 0 && stream.deltas == 0
			stream.response.validate(response)!
			return stream.finish()!
		}
		reply := extension.respond[Prompt, Answer](worker_request, .tool, provider, run)!
		fields := match i {
			2 { '"httpStatus":503' }
			3 { '"contextOverflow":true,"httpStatus":503' }
			else { '"httpStatus":503,"providerLimit":true' }
		}
		assert reply == '{"protocol":1,"name":"' + provider + '","failure":{' + fields + '}}'
	}
}

fn test_verified_error_cannot_become_a_preview_or_interrupted_retry() ! {
	head := 'HTTP/1.1 429 Error\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n\r\n'
	mut stream := CompletionStream{
		forward: fn (_ string, _ string, _ string) ! { assert false, 'Previewed an HTTP error' }
	}
	stream.wire(head.bytes(), u64(head.len))!
	if _ := stream.body(first_event.bytes(), 200) { assert false }
	if _ := stream.body('x'.repeat(body_limit + 1).bytes(), 429) { assert false }
	if _ := stream.response.validate(http.Response{status_code: 200, body: 'valid'}) { assert false }
	for cause in [error('http.request: response body ended early: received 1 of 14 bytes'),
		error('http.request: incomplete chunked response'),
		error_with_code('private', net.err_timed_out_code)] {
		run := fn [stream, cause] (_ Prompt) !Answer {
			return stream.response.transport_error(cause)
		}
		if _ := extension.respond[Prompt, Answer](worker_request, .tool, provider, run) {
			assert false, 'Partial HTTP error became an interruption'
		}
	}
}

fn test_every_event_is_bound_to_the_requested_model_before_forwarding() ! {
	chosen := 'qwen3:1.7b'
	mut stream := CompletionStream{
		selected: chosen
		forward: fn [chosen] (_ string, id string, _ string) ! { assert id == chosen }
	}
	stream.wire(stream_head.bytes(), u64(stream_head.len))!
	stream.body(complete_stream.replace(model, chosen).bytes(), 200)!
	assert stream.finish()!.model == chosen
	for event in [first_event, next_event, stop_event, usage_event] {
		mut mismatch := CompletionStream{
			selected: chosen
			forward: fn [chosen] (_ string, id string, _ string) ! { assert id == chosen }
		}
		mismatch.wire(stream_head.bytes(), u64(stream_head.len))!
		prefix := complete_stream.all_before(event).replace(model, chosen)
		if prefix.len > 0 { mismatch.body(prefix.bytes(), 200)! }
		before := mismatch.deltas
		mismatch.body(event.bytes(), 200) or {
			assert mismatch.deltas == before
			continue
		}
		assert false, 'Mismatched model in stream'
	}
}

fn test_status_reports_a_leading_private_channel_once_and_keeps_text_timing_separate() ! {
	for field in ['reasoning', 'reasoning_content', 'thinking'] {
		for leading in [true,false] {
			mut updates := &Updates{}
			mut stream := CompletionStream{
				separate_reasoning: true
				show_thinking: true
				status: fn [mut updates] (name string, selected string) ! {
					assert name == provider && selected == model
					updates.items << 'status'
				}
				first_text: fn [mut updates] (_ string,_ string, fragment string, _ i64) ! {
					updates.items << 'first:' + fragment
				}
				forward: fn [mut updates] (_ string,_ string, fragment string) ! {
					updates.items << fragment
				}
			}
			hidden := '"' + field + '":"never-shared"'
			with_status := first_event.replace('"content":"First 🌅"',hidden)
			repeat := next_event.replace('"content":" second."',hidden)
			start := if leading { with_status } else { first_event }
			stream.wire(stream_head.bytes(),u64(stream_head.len))!
			stream.body((start + repeat + repeat + next_event + stop_event + usage_event + end_event).bytes(),200)!
			assert !json2.encode(stream.finish()!).contains('never-shared')
			if leading {
				assert updates.items == ['status','first: second.']
			} else {
				assert updates.items == ['first:First 🌅',' second.']
			}
		}
	}
}
