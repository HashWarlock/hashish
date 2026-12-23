module main

import encoding.utf8
import json2
import net.http
import time

type Preview = fn (string, string, string) !

// net.http delivers the raw HTTP bytes before each decoded body fragment.
// Check the headers before allowing any text to reach the host, even when
// the first event arrives in the same read as the response status.
fn stream_headers(head string) !int {
	lines := head.split('\r\n')
	if lines[0].contains_any('\r\n') || (!lines[0].starts_with('HTTP/1.1 200 ')
		&& !lines[0].starts_with('HTTP/1.0 200 ')) {
		return error('Invalid stream status')
	}
	mut headers := map[string]string{}
	for line in lines[1..] {
		name := line.all_before(':').to_lower()
		if name == '' || !line.contains(':') || name.bytes().any(!it.is_alnum() && it != `-`)
			|| name in headers || line.contains_any('\r\n') {
			return error('Invalid stream headers')
		}
		headers[name] = line.all_after(':').trim(' \t').to_lower()
	}
	media := headers['content-type']!.split(';').map(it.trim(' \t'))
	if media[0] != 'text/event-stream' || media.len > 2
		|| (media.len == 2 && media[1] !in ['charset=utf-8', 'charset="utf-8"'])
		|| ('content-encoding' in headers && headers['content-encoding'] != 'identity')
		|| ('transfer-encoding' in headers && (headers['transfer-encoding'] != 'chunked'
		|| 'content-length' in headers)) {
		return error('Unsupported stream headers')
	}
	if 'content-length' !in headers { return -1 }
	length := headers['content-length']
	if length == '' || length.len > 5 || length.bytes().any(!it.is_digit()) || length.int() > body_limit {
		return error('Invalid stream length')
	}
	return length.int()
}

struct CompletionStream {
	forward Preview @[required]
	clock   time.StopWatch = time.new_stopwatch()
mut:
	head      []u8
	ready     bool
	expected  int
	received  int
	line      []u8
	data      string
	assistant bool
	content   string
	deltas    int
	stopped   bool
	metered   bool
	done      bool
	result    Answer
}

fn (mut s CompletionStream) wire(raw []u8, received u64) ! {
	if received > wire_limit || s.clock.elapsed() > 55 * time.second {
		return error('Local stream exceeded its limits')
	}
	if s.ready { return }
	for b in raw {
		if s.head.len >= 16 * 1024 || (b < 32 && b !in [`\t`, `\n`, `\r`]) || b >= 127 {
			return error('Invalid stream header')
		}
		s.head << b
		if s.head.len >= 4 && b == `\n` && s.head[s.head.len - 4..] == '\r\n\r\n'.bytes() {
			s.expected = stream_headers(s.head[..s.head.len - 4].bytestr())!
			s.ready = true
			return
		}
	}
}

// A single data line followed by a blank line is one local chat event.
// Buffer bytes until an entire line arrives. TCP can divide a UTF-8 code
// point, a JSON escape, or the two bytes of CRLF between reads.
fn (mut s CompletionStream) body(raw []u8, status int) ! {
	if raw.len == 0 { return }
	s.received += raw.len
	if !s.ready || status != 200 || s.received > body_limit || (s.expected >= 0 && s.received > s.expected) {
		return error('Invalid stream body')
	}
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

// json2 resolves duplicate object members when decoding into maps. Verify
// that no key vanished, including escaped spellings of a previous key.
fn member_count(raw string) int {
	mut quoted := false
	mut escaped := false
	mut total := 0
	for b in raw {
		if escaped {
			escaped = false
		} else if quoted && b == `\\` {
			escaped = true
		} else if b == `"` {
			quoted = !quoted
		} else if !quoted && b == `:` {
			total++
		}
	}
	return total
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
	if s.metered || member_count(raw) != decoded_members(data, 0)! || 'error' in data
		|| data['model']! != json2.Any(model) || data['choices']! !is []json2.Any {
		return error('Invalid stream event')
	}
	choices := data['choices']!.as_array()
	mut fragment := ''
	if !s.stopped {
		if choices.len != 1 || choices[0] !is map[string]json2.Any {
			return error('Expected a single choice')
		}
		choice := choices[0].as_map()
		if json2.encode(choice['index']!) != '0' || choice['delta']! !is map[string]json2.Any
			|| 'message' in choice {
			return error('Expected choice zero delta')
		}
		if choice['finish_reason']! == json2.Any('stop') {
			s.stopped = true
		} else if choice['finish_reason']! !is json2.Null {
			return error('Incomplete response')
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
		}
	} else if choices.len != 0 || 'usage' !in data || data['usage']! is json2.Null {
		return error('Expected final usage')
	}
	if 'usage' in data && data['usage']! !is json2.Null {
		if !s.stopped || data['usage']! !is map[string]json2.Any {
			return error('Invalid stream usage')
		}
		usage := data['usage']!.as_map()
		s.result = Answer{
			text:          text(s.content)!
			model:         model
			input_tokens:  count(usage['prompt_tokens']!)!
			output_tokens: count(usage['completion_tokens']!)!
		}
		s.metered = true
	}
	if fragment != '' { s.forward(provider, model, fragment)! }
}

fn (s CompletionStream) finish() !Answer {
	if !s.done || s.line.len != 0 || s.data != '' || (s.expected >= 0 && s.received != s.expected)
		|| s.clock.elapsed() > 55 * time.second {
		return error('Incomplete model stream')
	}
	return s.result
}

fn stream_chat(input Prompt, forward Preview) !Answer {
	mut request := model_request(input, true)!
	mut stream := &CompletionStream{forward: forward}
	request.on_progress = fn [mut stream] (_ &http.Request, raw []u8, received u64) ! {
		stream.wire(raw, received)!
	}
	request.on_progress_body = fn [mut stream] (_ &http.Request, raw []u8, _ u64, _ u64, status int) ! {
		stream.body(raw, status)!
	}
	response := request.do()!
	if response.status_code != 200 || response.body.len != stream.received {
		return error('Invalid stream response')
	}
	return stream.finish()!
}
