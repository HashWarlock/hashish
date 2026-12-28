module main

import encoding.utf8
import json2
import net.http
import sdk.extension
import time

type Preview = fn (string, string, string) !

type FirstText = fn (string, string, string, i64) !

struct CompletionStream {
	forward Preview @[required]
	turn extension.ReadTurn
	forward_tool fn (string, string, extension.ToolDelta) ! = extension.preview_tool
	first_text ?FirstText
	selected string = model
	separate_reasoning bool
	show_thinking bool
	status fn (string, string) ! = extension.preview_thinking
	clock   time.StopWatch = time.new_stopwatch()
mut:
	response  ProviderHead
	received  int
	line      []u8
	data      string
	error_event bool
	failure   ?IError
	assistant bool
	call_id string
	call_name string
	arguments string
	content   string
	deltas    int
	reason    string
	metered   bool
	private_delta bool
	done      bool
	result    Answer
}

fn (mut s CompletionStream) wire(raw []u8, received u64) ! {
	if s.clock.elapsed() > 55 * time.second { return extension.model_interrupted() }
	s.response.accept(raw, received, true)!
}

// A single data line followed by a blank line is one local chat event.
// Buffer bytes until an entire line arrives. TCP can divide a UTF-8 code
// point, a JSON escape, or the two bytes of CRLF between reads.
fn (mut s CompletionStream) body(raw []u8, status int) ! {
	if raw.len == 0 { return }
	s.received += raw.len
	if !s.response.ready || status != s.response.status || s.received > body_limit
		|| (s.response.expected >= 0 && s.received > s.response.expected) {
		return error('Invalid stream body')
	}
	// The HTTP client retains the bounded error body until framing is complete.
	// No part of it is an assistant event, even if it resembles a valid SSE.
	if status != 200 { return }
	for b in raw {
		if b != `\n` {
			s.line << b
			continue
		}
		line := s.line.bytestr().trim_string_right('\r')
		s.line.clear()
		if line.contains('\r') || !utf8.validate_str(line) {
			return error('Invalid stream line')
		}
		if line == '' {
			if s.data != '' {
				s.event(s.data)!
				s.data = ''
				s.error_event = false
			} else if s.error_event {
				return error('Missing provider error data')
			}
		} else if line.starts_with(':') && !s.done {
			continue
		} else if line in ['event: error', 'event:error'] && !s.done && !s.error_event
			&& s.data == '' && s.failure == none && !s.metered && s.reason == '' {
			s.error_event = true
		} else if !s.done && line.starts_with('data:') && s.data == '' {
			s.data = line[5..].trim(' \t')
			if s.data == '' { return error('Empty stream event') }
		} else {
			return error('Unexpected stream field')
		}
	}
}

// json2.Any merges duplicate keys and rounds numbers through f64. Count
// the original keys and check integer spelling before accepting a zero
// token count or choice index. Unrelated metadata may still use floats.
fn member_count(raw string) !int {
	mut scanner := json2.new_scanner(raw)
	mut previous := json2.Token{}
	mut root := ''
	mut depth := 0
	mut total := 0
	for {
		token := scanner.next()!
		match token.kind {
			.eof { return total }
			.lcbr, .lsbr { depth++ }
			.rcbr, .rsbr { depth-- }
			.colon {
				total++
				key := previous.literal()
				if depth == 1 {
					root = key
				} else if (root == 'usage' && depth == 2 && key in ['prompt_tokens', 'completion_tokens', 'total_tokens'])
					|| (root == 'choices' && depth in [3, 6] && key == 'index') {
					number := scanner.next()!
					if number.kind != .int || !number.lit.all(it.is_digit()) {
						return error('Expected unsigned integer')
					}
				}
			}
			else {}
		}
		previous = token
	}
}

fn decoded_members(value json2.Any, depth int) !int {
	if depth > 12 { return error('Nested stream event') }
	mut total := 0
	match value {
		map[string]json2.Any {
			total = value.len
			for _, child in value { total += decoded_members(child, depth + 1)! }
		}
		[]json2.Any {
			for child in value { total += decoded_members(child, depth + 1)! }
		}
		else {}
	}
	return total
}

fn (mut s CompletionStream) event(raw string) ! {
	if raw == '[DONE]' && (s.metered || s.failure != none) && !s.done && !s.error_event {
		s.done = true
		return
	}
	data := json2.decode[map[string]json2.Any](raw, strict: true)!
	unique := member_count(raw)! == decoded_members(data, 0)!
	action := stream_event_kind(unique, data.len, s.error_event, 'error' in data,
		s.reason != '', s.metered, s.failure != none)
	if action == 0 { return error('Invalid stream event') }
	if action == 2 {
		// Keep only the redacted outcome. Release it after HTTP framing,
		// length and the end of the stream have all been validated.
		s.failure = extension.model_stream_error(stream_diagnostic(data)!)
		return
	}
	if data['model']! != json2.Any(s.selected) || data['choices']! !is []json2.Any {
		return error('Invalid stream event')
	}
	choices := data['choices']!.as_array()
	// Capture only the transition before any ordinary output. The
	// status callback has no argument for reasoning text.
	waiting := s.show_thinking && !s.private_delta && s.deltas == 0
	mut fragment := ''
	if s.reason == '' {
		if choices.len != 1 || choices[0] !is map[string]json2.Any {
			return error('Expected a single choice')
		}
		choice := choices[0].as_map()
		if json2.encode(choice['index']!) != '0' || choice['delta']! !is map[string]json2.Any
			|| 'message' in choice {
			return error('Expected choice zero delta')
		}
		if choice['finish_reason']! !is json2.Null {
			s.reason = if s.turn.limit > 0 && choice['finish_reason']! == json2.Any('tool_calls') {
				'tool_calls'
			} else { finish_reason(choice['finish_reason']!)! }
		}
		delta := choice['delta']!.as_map()
		if 'role' in delta {
			if delta['role']! != json2.Any('assistant') { return error('Unexpected role') }
			s.assistant = true
		}
		if !s.assistant { return error('Missing assistant role') }
		mut calls := []json2.Any{}
		for field, value in delta {
			if field == 'content' && value is string {
				fragment = value
			} else if s.separate_reasoning && field in ['reasoning', 'reasoning_content', 'thinking']
				&& value is string {
				// Only the presence bit survives this event.
				if value.len > 0 { s.private_delta = true }
				continue
			} else if field == 'tool_calls' && value is []json2.Any {
				calls = value.clone()
			} else if field != 'role' && value !is json2.Null {
				return error('Unsupported stream delta')
			}
		}
		tool := s.call_id != '' || calls.len > 0
		if (tool && (fragment.len > 0 || s.private_delta))
			|| (s.reason != '' && (s.reason == 'tool_calls') != tool) {
			return error('Mixed model stream')
		}
		if calls.len > 0 { s.tool_delta(calls)! }
		if fragment.len > 0 {
			s.deltas++
			if s.deltas > 300 || s.content.len + fragment.len > 4096 || !utf8.validate_str(fragment)
				|| fragment.bytes().any(it == 127 || (it < 32 && it !in [`\t`, `\n`, `\r`])) {
				return error('Invalid chat fragment')
			}
			s.content += fragment
			if s.separate_reasoning { check_public_text(s.content)! }
		}
	} else if choices.len != 0 || 'usage' !in data || data['usage']! is json2.Null {
		return error('Expected final usage')
	}
	if 'usage' in data && data['usage']! !is json2.Null {
		if s.reason == '' || data['usage']! !is map[string]json2.Any {
			return error('Invalid stream usage')
		}
		if s.private_delta && s.content == '' { return error('Missing public assistant text') }
		usage := data['usage']!.as_map()
		if s.call_id != '' {
			s.result = Answer{
				model: s.selected
				input_tokens: count(usage['prompt_tokens']!)!
				output_tokens: count(usage['completion_tokens']!)!
			}
		} else {
			s.result = measured_answer(s.selected, s.content, s.reason, usage)!
		}
		s.metered = true
	}
	if waiting && s.private_delta { s.status(provider, s.selected)! }
	// Read turns expose only a fully authorized final answer.
	if fragment == '' || s.turn.limit > 0 { return }
	if s.deltas == 1 {
		if first := s.first_text {
			first(provider, s.selected, fragment, s.clock.elapsed().milliseconds())!
			return
		}
	}
	s.forward(provider, s.selected, fragment)!
}

// Precisely one error object. Model output, usage, arbitrary metadata or
// a mixed response cannot turn untrusted conversation text into a retry.
fn stream_diagnostic(data map[string]json2.Any) !string {
	if data.len != 1 || data['error']! !is map[string]json2.Any {
		return error('Expected a provider error')
	}
	detail := data['error']!.as_map()
	message := detail['message']!
	if message !is string || message.str().trim_space() == '' {
		return error('Missing provider diagnostic')
	}
	mut codes := map[string]json2.Any{}
	for key, value in detail {
		if key == 'message' { continue }
		if key !in ['code', 'type'] || (value !is string && !(key == 'code'
			&& (value is int || value is i64 || value is u64))) {
			return error('Invalid provider error field')
		}
		codes[key] = value
	}
	if codes.len == 0 { return message.str() }
	return message.str() + '\n' + json2.encode(codes)
}

fn (s CompletionStream) finish() !Answer {
	// A clean EOF at a verified event boundary can still cut short a stream.
	// Broken, unvalidated event data is a protocol failure instead.
	pending := s.line.len != 0 || s.data != '' || s.error_event
	expired := s.clock.elapsed() > 55 * time.second
	action := stream_end_action(s.response.ready, s.response.status, s.received,
		s.response.expected, pending, s.failure != none, s.done, s.deltas > 0,
		expired)
	match action {
		1 {
			failure := s.failure or { return error('Missing model failure') }
			return failure
		}
		2 {
			// Missing [DONE] after a complete, validated usage event.
			if s.metered && !expired && (s.response.expected == -1 || s.received == s.response.expected) {
				return extension.model_failure_usage(extension.model_interrupted(), s.selected,
					s.result.input_tokens, s.result.output_tokens)
			}
			return extension.model_interrupted()
		}
		3 {
			if s.call_id != '' {
				return extension.model_tool_call(s.call_id, s.call_name, s.arguments,
					s.selected, s.result.input_tokens, s.result.output_tokens)
			}
			return s.result
		}
		else { return error('Invalid model stream') }
	}
}

fn stream_chat(input Prompt, selected string, forward Preview, options RequestOptions) !Answer {
	mut request := request_for(input, selected, true, options)!
	mut stream := &CompletionStream{
		response: ProviderHead{selected: selected}
		forward: forward
		turn: read_mode(input.context, true)!
		first_text: extension.timed_preview
		selected: selected
		separate_reasoning: options.thinking_level != none
		show_thinking: (options.thinking_level or { '' }) == 'high' && 'purpose' !in input.context
	}
	request.on_progress = fn [mut stream] (_ &http.Request, raw []u8, received u64) ! {
		stream.wire(raw, received)!
	}
	request.on_progress_body = fn [mut stream] (_ &http.Request, raw []u8, _ u64, _ u64, status int) ! {
		stream.body(raw, status)!
	}
	response := stream.response.exchange(request) or {
		if stream.error_event || stream.failure != none { return error('Invalid provider error stream') }
		return err
	}
	if response.body.len != stream.received {
		return error('Invalid stream response')
	}
	return stream.finish()!
}
