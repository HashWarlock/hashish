module extensions

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.schema { schema_integer }
import hashish.internal.model { ToolPrefix, encode, field, json_member_count, parse_json, str_field }
import json2
import time

// A JSON text sequence before the normal (possibly pretty-printed) reply.
// Only registered model workers can use it. Ordinary invocations validate
// the stream but have no publication hook. Total pipe limits still apply.
pub type ObserveDelta = fn ()

pub fn ignore_delta() {}

pub type PublishPreview = fn (string, string) !

pub fn ignore_preview(_ string, _ string) ! {}

// Capture accepted text frames even if the final reply is interrupted.
// Keep private text and worker-supplied labels out of this callback.
@[params]
pub struct StreamObserver {
pub:
	finish fn (int, i64) = ignore_stream
	thinking fn () ! = reject_thinking
	arguments fn (string, ToolPrefix) ! = reject_arguments
}

fn ignore_stream(_ int, _ i64) {}

fn reject_thinking() ! {
	return error('No thinking status handler')
}

fn reject_arguments(_ string, _ ToolPrefix) ! {
	return error('No private tool checkpoint handler')
}

struct ModelStream {
	name string
	expected_model string
	publish PublishPreview = ignore_preview
	first_delta ObserveDelta = ignore_delta
	offer_thinking bool
	discard_thinking bool
	thinking fn () ! = reject_thinking
mut:
	saw_thinking bool
	thinking_due time.Duration
	read_turn bool
	request string
	allowed []string
	used []string
	prefix ToolPrefix
	arguments fn (string, ToolPrefix) ! = reject_arguments
	started bool
	provider_ms i64 = -1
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
	if !utf8.validate_str(raw) { return error(invalid_response) }
	value := parse_json(raw) or { return error(invalid_response) }
	if value !is map[string]json2.Any { return error(invalid_response) }
	item := value.as_map()
	model_name := str_field(item, 'model')
	if 'thinking' in item {
		exact := item.len == 4 && json_member_count(raw, true) == 4
			&& encode(field(item, 'protocol')) == '1' && field(item, 'thinking') == json2.Any(true)
		bound := str_field(item, 'name') == s.name && model_name == s.expected_model
		if !contracts.live_signal(s.offer_thinking || s.discard_thinking, exact, bound, s.saw_thinking, s.count, s.prefix.frames) {
			return error(invalid_response)
		}
		s.saw_thinking = true
		// An ordinary direct invocation validates the same stream but
		// never schedules a checkpoint or calls an observer.
		if s.offer_thinking {
			s.thinking_due = now + 100 * time.millisecond
		}
		return
	}
	if 'toolDelta' in item {
		part := field(item, 'toolDelta').as_map()
		sequence, outside := schema_integer(field(part, 'sequence'))
		if !s.read_turn || s.count != 0 || s.request == '' || item.len != 4 || part.len != 4
			|| json_member_count(raw, true) != 8 || encode(field(item, 'protocol')) != '1'
			|| str_field(item, 'name') != s.name || outside != 0 || sequence < 0 || sequence >= 300
			|| (s.expected_model != '' && s.expected_model != model_name) {
			return error(invalid_response)
		}
		id := str_field(part, 'id')
		name := str_field(part, 'name')
		s.prefix = s.prefix.extend(id, name, model_name, int(sequence), str_field(part, 'arguments'),
			name in s.allowed && id !in s.used) or { return error(invalid_response) }
		if s.due == 0 { s.due = now + 100 * time.millisecond }
		return
	}
	if s.read_turn || s.prefix.frames > 0 { return error(invalid_response) }
	delta := str_field(item, 'delta')
	timed := 'firstTextMs' in item
	ms, outside := schema_integer(field(item, 'firstTextMs'))
	if json_member_count(raw, true) != item.len
		|| !contracts.stream_frame(s.count, item.len, timed, outside == 0, ms, now.milliseconds())
		|| encode(field(item, 'protocol')) != '1' || str_field(item, 'name') != s.name
		|| model_name.len == 0 || model_name.len > 128 || (s.count > 0 && model_name != s.model)
		|| (s.expected_model != '' && model_name != s.expected_model)
		|| delta.len == 0 || s.text.len + delta.len > 4096
		|| delta.bytes().any(it == 127 || (it < 32 && it !in [`\n`, `\t`, `\r`])) {
		return error(invalid_response)
	}
	if timed { s.provider_ms = ms }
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
	// A status arriving first must not shorten the coalescing window
	// of the first public text or private argument checkpoint.
	if s.thinking_due > 0 && now >= s.thinking_due {
		s.thinking_due = 0
		s.thinking()!
	}
	if s.due > 0 && now >= s.due {
		s.due = 0
		if s.prefix.frames > 0 {
			s.arguments(s.request, s.prefix)!
		} else if s.text.trim_space() != '' {
			s.publish(s.model, s.text)!
		}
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
