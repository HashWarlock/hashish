module chord

// The launcher's half of packages/chord/src/node/tui/pipe.ts.
// See docs/vroom/PI-LICENSE. Frames are inert, never commands or grants.
import encoding.binary
import encoding.utf8
import hashish.internal.model { encode }
import json2

// The outer length includes the 4-byte header length but excludes itself.
// Only the sandbox-to-launcher direction has the smaller header limit.
pub const max_pipe_frame = 17 * 1024 * 1024
pub const max_pipe_header = 1024 * 1024

pub struct LauncherMessage {
pub:
	kind    string
	data    string
	bytes   []u8
	socket  i64
	columns i64
	rows    i64
	id      i64
	name    string
	value   json2.Any = json2.null
	message string
}

fn pipe_number(n i64) !json2.Any {
	if n < -binary_max_integer || n > binary_max_integer {
		return error('Invalid terminal pipe integer')
	}
	return json2.Any(n)
}

fn pipe_text(text string) ![]u8 {
	if text.len > max_pipe_frame - 4 || !utf8.validate_str(text) {
		return error('Invalid terminal pipe text')
	}
	return text.bytes()
}

// Header fields retain insertion order, matching the launcher. Check the
// JSON tree and raw sizes first, then the actual serialized size. A large
// startup or reply may exceed the separate link codec's 4 MiB wire limit.
fn pipe_frame(header map[string]json2.Any, body []u8) ![]u8 {
	if body.len > max_pipe_frame - 4 { return error('Terminal frame too large') }
	room := max_pipe_frame - 4 - body.len
	value := json2.Any(header)
	json_budget(value, 0, room) or { return error('Invalid terminal pipe header') }
	mut size := LinkSize{}
	size.count(value) or { return error('Terminal pipe header item limit') }
	text := encode(value)
	if text.len > room { return error('Terminal frame too large') }
	length := 4 + text.len + body.len
	mut out := []u8{len: 8, cap: length + 4}
	binary.big_endian_put_u32(mut out, u32(length))
	binary.big_endian_put_u32_at(mut out, u32(text.len), 4)
	out << text.bytes()
	out << body
	return out
}

// A start frame carries the caller's JSON metadata and the opaque source
// text as its body. This codec never loads or evaluates a bundle.
pub fn start_frame(start json2.Any, source string) ![]u8 {
	return pipe_frame({
		'kind':  json2.Any('start')
		'start': start
	}, pipe_text(source)!)
}

// The variant selects the fields on the wire. In particular binary
// attachments and socket messages are never embedded in header JSON.
pub fn launcher_frame(message LauncherMessage) ![]u8 {
	mut header := {
		'kind': json2.Any(message.kind)
	}
	match message.kind {
		'input' { return pipe_frame(header, pipe_text(message.data)!) }
		'resize' {
			header['columns'] = pipe_number(message.columns)!
			header['rows'] = pipe_number(message.rows)!
		}
		'socket_opened', 'socket_message', 'socket_closed' {
			header['socket'] = pipe_number(message.socket)!
			if message.kind == 'socket_message' { return pipe_frame(header, message.bytes) }
		}
		'reply', 'attached', 'refused' {
			header['id'] = pipe_number(message.id)!
			if message.kind == 'attached' {
				header['name'] = message.name
				return pipe_frame(header, message.bytes)
			}
			if message.kind == 'refused' {
				header['message'] = message.message
			} else {
				header['value'] = message.value
			}
		}
		else { return error('Unknown launcher message') }
	}
	return pipe_frame(header, [])
}
