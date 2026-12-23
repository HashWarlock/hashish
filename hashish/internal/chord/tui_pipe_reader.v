module chord

import encoding.binary
import hashish.internal.model { encode, field, str_field }
import json2
import strings

// A well-formed request is still untrusted. A separate launcher must
// authorize each action before using a path, clipboard value or URL.
pub struct BridgeRequest {
pub:
	kind string
	path string
	text string
	url  string
}

pub struct SandboxMessage {
pub:
	kind    string
	data    string
	socket  i64
	bytes   []u8
	id      i64
	request BridgeRequest
	message string
	code    i64
}

// Keep only one unfinished frame. The caller supplies bounded chunks and
// owns every byte or string returned from push, even after buffer reuse.
pub struct FrameReader {
mut:
	buffer []u8
	total  int
	header int
	closed bool
}

pub fn (r &FrameReader) buffered_bytes() int {
	return r.buffer.len
}

fn (mut r FrameReader) close_pipe() {
	r.buffer = []u8{}
	r.closed = true
}

// Report a truncated frame even when no subsequent traffic arrives.
pub fn (mut r FrameReader) finish() ! {
	if r.closed { return error('Terminal pipe reader closed') }
	pending := r.buffer.len
	r.close_pipe()
	if pending != 0 { return error('Truncated terminal pipe frame') }
}

// Fail the entire call on any bad frame. A caller must discard this
// reader on failure, just as Chord ends its sandbox on a malformed pipe.
pub fn (mut r FrameReader) push(chunk []u8) ![]SandboxMessage {
	if r.closed { return error('Terminal pipe reader closed') }
	return r.consume_pipe(chunk) or {
		r.close_pipe()
		return err
	}
}

fn (mut r FrameReader) consume_pipe(chunk []u8) ![]SandboxMessage {
	if chunk.len > max_pipe_frame + 4 { return error('Terminal pipe chunk too large') }
	mut messages := []SandboxMessage{}
	mut pos := 0
	for pos < chunk.len {
		// Read each prefix before reserving space for the next field.
		target := if r.buffer.len < 4 {
			4
		} else if r.buffer.len < 8 {
			8
		} else {
			r.total
		}
		count := int_min(chunk.len - pos, target - r.buffer.len)
		needed := r.buffer.len + count
		if needed > r.buffer.cap {
			capacity := int_min(max_pipe_frame + 4, int_max(needed, int_max(256, 2 * r.buffer.cap)))
			mut next := []u8{cap: capacity}
			next << r.buffer
			r.buffer = next
		}
		r.buffer << chunk[pos..pos + count]
		pos += count
		if needed < target { break }
		if target == 4 {
			length := binary.big_endian_u32(r.buffer)
			if length < 4 || length > u32(max_pipe_frame) {
				return error('Malformed terminal pipe frame')
			}
			r.total = int(length) + 4
			continue
		}
		if target == 8 {
			header := binary.big_endian_u32_at(r.buffer, 4)
			if header == 0 || header > u32(max_pipe_header) || header > u32(r.total - 8) {
				return error('Malformed terminal pipe header')
			}
			r.header = int(header)
			continue
		}
		if messages.len == max_link_items { return error('Terminal message batch too large') }
		payload_at := 8 + r.header
		messages << sandbox_message(r.buffer[8..payload_at], r.buffer[payload_at..]) or {
			return error('Malformed terminal pipe message')
		}
		r.buffer.clear()
	}
	return messages
}

// Number.isSafeInteger permits signed values. Never narrow an untrusted
// number first, and never coerce strings, null or booleans to integers.
fn pipe_integer(value json2.Any) !i64 {
	match value {
		int, i8, i16, i32, i64, u8, u16, u32, u64, f32, f64 {
			n := value.f64()
			if n >= f64(-binary_max_integer) && n <= f64(binary_max_integer) && n == f64(i64(n)) {
				return i64(n)
			}
		}
		else {}
	}
	return error('Invalid terminal pipe integer')
}

fn bridge_request(value json2.Any) !BridgeRequest {
	if value !is map[string]json2.Any { return error('Invalid terminal request') }
	kind := str_field(value, 'kind')
	match kind {
		'base' { return BridgeRequest{ kind: kind } }
		'fetch', 'attach' {
			if field(value, 'path') is string {
				return BridgeRequest{ kind: kind, path: str_field(value, 'path') }
			}
		}
		'copy' {
			if field(value, 'text') is string {
				return BridgeRequest{ kind: kind, text: str_field(value, 'text') }
			}
		}
		'open' {
			if field(value, 'url') is string {
				return BridgeRequest{ kind: kind, url: str_field(value, 'url') }
			}
		}
		else {}
	}
	return error('Invalid terminal request')
}

// Mirror String(message) for JSON values. Arrays join their elements,
// using an empty field for null, with no evaluation of object properties.
fn pipe_failure(value json2.Any, mut text strings.Builder) ! {
	match value {
		string { text.write_string(value) }
		map[string]json2.Any {
			if 'toString' in value { return error('Invalid terminal failure message') }
			text.write_string('[object Object]')
		}
		[]json2.Any {
			for i, item in value {
				if i > 0 { text.write_u8(`,`) }
				if item !is json2.Null { pipe_failure(item, mut text)! }
			}
		}
		else { text.write_string(encode(value)) }
	}
}

fn sandbox_message(header []u8, body []u8) !SandboxMessage {
	value := link_parse(header)!
	if value !is map[string]json2.Any { return error('Invalid terminal header') }
	kind := str_field(value, 'kind')
	match kind {
		'write' {
			// Buffer.toString retains the BOM and replaces an incomplete
			// sequence at the end of this frame, independent of the next.
			mut decoder := OutputDecoder{}
			text := decoder.decode(body)!
			return SandboxMessage{
				kind: kind
				data: if decoder.have > 0 {
					text + '\ufffd'
				} else {
					text
				}
			}
		}
		'socket_open', 'socket_close', 'socket_send' {
			socket := pipe_integer(field(value, 'socket'))!
			if kind == 'socket_send' {
				return SandboxMessage{ kind: kind, socket: socket, bytes: body.clone() }
			}
			return SandboxMessage{ kind: kind, socket: socket }
		}
		'request' {
			return SandboxMessage{
				kind:    kind
				id:      pipe_integer(field(value, 'id'))!
				request: bridge_request(field(value, 'request'))!
			}
		}
		'outdated' { return SandboxMessage{ kind: kind } }
		'failed' {
			mut text := strings.new_builder(32)
			if message := value['message'] {
				pipe_failure(message, mut text)!
			} else {
				text.write_string('undefined')
			}
			return SandboxMessage{ kind: kind, message: text.str() }
		}
		'exit' {
			code := pipe_integer(field(value, 'code')) or { i64(1) }
			return SandboxMessage{ kind: kind, code: code }
		}
		else { return error('Unknown terminal pipe message') }
	}
}
