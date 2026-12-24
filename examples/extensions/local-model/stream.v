module main

import encoding.utf8
import json2
import net.http
import sdk.extension
import time

type Preview = fn (string, string, string) !

struct CompletionStream {
	forward Preview @[required]
	selected string = model
	separate_reasoning bool
	clock   time.StopWatch = time.new_stopwatch()
mut:
	response  ProviderHead
	received  int
	line      []u8
	data      string
	assistant bool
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
			}
		} else if line.starts_with(':') && !s.done {
			continue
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
				} else if (root == 'usage' && depth == 2 && key in ['prompt_tokens', 'completion_tokens'])
					|| (root == 'choices' && depth == 3 && key == 'index') {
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
	if raw == '[DONE]' && s.metered && !s.done {
		s.done = true
		return
	}
	data := json2.decode[map[string]json2.Any](raw, strict: true)!
	if s.metered || member_count(raw)! != decoded_members(data, 0)! || 'error' in data
		|| data['model']! != json2.Any(s.selected) || data['choices']! !is []json2.Any {
		return error('Invalid stream event')
	}
	choices := data['choices']!.as_array()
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
			s.reason = finish_reason(choice['finish_reason']!)!
		}
		delta := choice['delta']!.as_map()
		if 'role' in delta {
			if delta['role']! != json2.Any('assistant') { return error('Unexpected role') }
			s.assistant = true
		}
		if !s.assistant { return error('Missing assistant role') }
		for field, value in delta {
			if field == 'content' && value is string {
				fragment = value
			} else if s.separate_reasoning && field in ['reasoning', 'reasoning_content', 'thinking']
				&& value is string {
				// Keep only a presence bit for rejecting ambiguous empty replies.
				if value.len > 0 { s.private_delta = true }
				continue
			} else if field == 'tool_calls' && value is []json2.Any && value.len == 0 {
				continue
			} else if field != 'role' && value !is json2.Null {
				return error('Unsupported stream delta')
			}
		}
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
		s.result = measured_answer(s.selected, s.content, s.reason, data['usage']!.as_map())!
		s.metered = true
	}
	if fragment != '' { s.forward(provider, s.selected, fragment)! }
}

fn (s CompletionStream) finish() !Answer {
	// A clean EOF at a verified event boundary can still cut short a stream.
	// Broken, unvalidated event data is a protocol failure instead.
	if s.line.len != 0 || s.data != '' || !s.response.ready {
		return error('Invalid model stream')
	}
	if !s.done && s.deltas == 0 { return error('Empty model stream') }
	if !s.done || (s.response.expected >= 0 && s.received != s.response.expected)
		|| s.clock.elapsed() > 55 * time.second {
		return extension.model_interrupted()
	}
	return s.result
}

fn stream_chat(input Prompt, selected string, forward Preview, options RequestOptions) !Answer {
	mut request := request_for(input, selected, true, options)!
	mut stream := &CompletionStream{
		forward: forward
		selected: selected
		separate_reasoning: options.thinking_level != none
	}
	request.on_progress = fn [mut stream] (_ &http.Request, raw []u8, received u64) ! {
		stream.wire(raw, received)!
	}
	request.on_progress_body = fn [mut stream] (_ &http.Request, raw []u8, _ u64, _ u64, status int) ! {
		stream.body(raw, status)!
	}
	response := stream.response.exchange(request)!
	if response.body.len != stream.received {
		return error('Invalid stream response')
	}
	return stream.finish()!
}
