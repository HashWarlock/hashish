module extensions

import encoding.utf8
import hashish.internal.model { encode, field, json_member_count, parse_json, str_field }
import json2
import time

// A JSON text sequence before the normal (possibly pretty-printed) reply.
// Only registered model workers can use it. Ordinary invocations validate
// the stream but have no publication hook. Total pipe limits still apply.
pub type ObserveDelta = fn ()

pub fn ignore_delta() {}

pub type PublishPreview = fn (string, string) !

pub fn ignore_preview(_ string, _ string) ! {}

struct ModelStream {
	name string
	expected_model string
	publish PublishPreview = ignore_preview
	first_delta ObserveDelta = ignore_delta
mut:
	fragment string
	model string
	text string
	due time.Duration
	count int
	final_started bool
}

pub struct PreviewDenied {
	Error
}

fn (mut s ModelStream) append(raw string, now time.Duration) ! {
	if s.count >= 300 || !utf8.validate_str(raw) || json_member_count(raw, false) != 4 { return error(invalid_response) }
	value := parse_json(raw) or { return error(invalid_response) }
	if value !is map[string]json2.Any { return error(invalid_response) }
	item := value.as_map()
	model_name := str_field(item, 'model')
	delta := str_field(item, 'delta')
	if item.len != 4 || encode(field(item, 'protocol')) != '1' || str_field(item, 'name') != s.name
		|| model_name.len == 0 || model_name.len > 128 || (s.count > 0 && model_name != s.model)
		|| (s.expected_model != '' && model_name != s.expected_model)
		|| delta.len == 0 || s.text.len + delta.len > 4096
		|| delta.bytes().any(it == 127 || (it < 32 && it !in [`\n`, `\t`, `\r`])) {
		return error(invalid_response)
	}
	s.count++
	if s.count == 1 { s.first_delta() }
	s.model = model_name
	s.text += delta
	if s.due == 0 { s.due = now + 100 * time.millisecond }
}

// Poll even when the pipe is idle. Coalesce bursts on a trailing 100 ms
// timer, with at most one synchronous write. A final frame cancels pending
// progress, so fast completions need no additional database transaction.
fn (mut s ModelStream) consume(block string, now time.Duration) !string {
	if s.name == '' || s.final_started { return block }
	mut rest := block
	if rest.len > 0 && s.fragment.len > 0 {
		rest = s.fragment + rest
		s.fragment = ''
	}
	for rest.len > 0 {
		if rest[0] != 0x1e {
			s.final_started = true
			return rest
		}
		end := rest.index_u8(`\n`)
		if end < 0 {
			s.fragment = rest
			break
		}
		s.append(rest[1..end], now)!
		rest = rest[end + 1..]
	}
	if s.due > 0 && now >= s.due {
		s.due = 0
		if s.text.trim_space() != '' { s.publish(s.model, s.text)! }
	}
	return ''
}

fn (s ModelStream) check_final(output map[string]json2.Any) ! {
	if s.fragment.len != 0 || (s.expected_model != '' && str_field(output, 'model') != s.expected_model)
		|| (s.count > 0 && (s.text == '' || s.model != str_field(output, 'model')
		|| !str_field(output, 'text').starts_with(s.text))) {
		return error(invalid_response)
	}
}
