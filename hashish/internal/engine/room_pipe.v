module engine

import encoding.base64
import os
import hashish.internal.nativeprocess

// stdin carries one base64 frame per line in either mode. Bound the input
// before the decoder sees it. Only tiny control frames are valid here.
struct LinkInput {
mut:
	buffer string
}

fn (mut input LinkInput) next() !([]u8, bool) {
	if !input.buffer.contains('\n') {
		chunk, eof := nativeprocess.link_input()!
		if eof {
			if input.buffer != '' { return error('Unterminated link frame') }
			return []u8{}, true
		}
		input.buffer += chunk
	}
	line := input.buffer.index('\n') or {
		if input.buffer.len > 8193 { return error('Oversized link frame') }
		return []u8{}, false
	}
	raw := input.buffer[..line].trim_string_right('\r')
	input.buffer = input.buffer[line + 1..]
	if raw.len == 0 || raw.len > 8192 { return error('Invalid link frame length') }
	data := base64.decode_strict(raw)!
	if base64.encode(data) != raw { return error('Malformed link input') }
	return data, false
}

// One CLI process owns one standard input/output pair and one binding.
// The launcher handles arbitrary chunk boundaries and operating system EOF.
// The shared IPC adapter handles listeners, errors and disconnect ordering.
struct RoomPipe {
mut:
	input        LinkInput
	closed       bool
	receive      ?fn (?[]u8)
	disconnected ?fn ()
}

fn (p &RoomPipe) connected() bool { return !p.closed }

fn (mut p RoomPipe) attach(receive fn (?[]u8), disconnected fn ()) u64 {
	p.receive = receive
	p.disconnected = disconnected
	return 1
}

fn (mut p RoomPipe) detach(token u64) {
	if token != 1 { return }
	p.receive = none
	p.disconnected = none
}

fn (mut p RoomPipe) disconnect() {
	if p.closed { return }
	p.closed = true
	if sink := p.disconnected { sink() }
}

fn (mut p RoomPipe) advance() ! {
	if p.closed { return }
	data, eof := p.input.next()!
	if eof {
		p.disconnect()
		return
	}
	if data.len > 0 {
		sink := p.receive or { return error('No Vroom reader') }
		sink(data)
	}
}

fn (mut p RoomPipe) send(data []u8, complete fn (bool)) !bool {
	if p.closed { return error('Vroom pipe closed') }
	mut output := os.stdout()
	output.writeln(base64.encode(data))!
	output.flush()
	complete(true)
	return true
}
