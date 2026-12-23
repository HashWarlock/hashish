module chord

import encoding.binary
import encoding.hex
import json2

struct PipeFixture {
	revision     string
	frame_limit  int
	header_limit int
	outgoing     []PipeSent
	incoming     []PipeReceived
	invalid      []PipeMalformed
	limits       []PipeBoundary
}

struct PipeSent {
	launcher LauncherMessage
	start    json2.Any = json2.null
	source   string
	wire     string
}

struct PipeReceived {
	wire     string
	expected SandboxMessage
}

struct PipeMalformed {
	name string
	wire string
}

struct PipeBoundary {
	header   int
	body     int
	accepted bool
}

fn pipe_fixture() !PipeFixture {
	raw := $embed_file('@VMODROOT/hashish/internal/chord/testdata/pi-tui-pipe.json').to_string()
	pi := json2.decode[PipeFixture](raw, strict: true)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.frame_limit == max_pipe_frame
	assert pi.header_limit == max_pipe_header
	return pi
}

fn test_pinned_pipe_launcher_and_start_bytes() ! {
	pi := pipe_fixture()!
	assert pi.outgoing.len == 16
	for i, sample in pi.outgoing {
		wire := if sample.launcher.kind == '' {
			start_frame(sample.start, sample.source)!
		} else {
			launcher_frame(sample.launcher)!
		}
		assert hex.encode(wire) == sample.wire, 'Launcher frame ${i}'
	}
}

fn test_pinned_pipe_reads_complete_fragmented_and_coalesced_messages() ! {
	pi := pipe_fixture()!
	assert pi.incoming.len == 34
	mut joined := []u8{}
	mut expected := []SandboxMessage{}
	for i, sample in pi.incoming {
		packet := hex.decode(sample.wire)!
		joined << packet
		expected << sample.expected
		// Include both empty chunks, every split inside both lengths,
		// and splits within UTF-8 text, headers and socket bytes.
		for cut in 0 .. packet.len + 1 {
			mut reader := FrameReader{}
			mut messages := reader.push(packet[..cut])!
			if cut < packet.len {
				assert messages.len == 0
				assert reader.buffered_bytes() == cut
			}
			messages << reader.push(packet[cut..])!
			matches := messages.len == 1 && messages[0] == sample.expected
			assert matches, 'Sandbox frame ${i}, split ${cut}'
			assert reader.buffered_bytes() == 0
			reader.finish()!
		}
	}
	for step in [1, 3, 7, 64, 257, joined.len] {
		mut reader := FrameReader{}
		mut actual := []SandboxMessage{}
		for pos := 0; pos < joined.len; pos += step {
			actual << reader.push(joined[pos..int_min(pos + step, joined.len)])!
		}
		reader.finish()!
		matches := actual == expected
		assert matches, 'Joined stream step ${step}'
	}
}

fn pipe_reject(bytes []u8, name string) {
	mut reader := FrameReader{}
	if _ := reader.push(bytes) {
		assert false, 'Accepted ${name}'
	}
	assert reader.buffered_bytes() == 0
	if _ := reader.push([]) {
		assert false, 'Reused failed reader'
	}
}

fn pipe_packet(header string, payload []u8) []u8 {
	mut bytes := binary.big_endian_get_u32(u32(4 + header.len + payload.len))
	bytes << binary.big_endian_get_u32(u32(header.len))
	bytes << header.bytes()
	bytes << payload
	return bytes
}

fn test_pinned_pipe_rejections_and_fail_closed_state() ! {
	pi := pipe_fixture()!
	assert pi.invalid.len == 32
	first := hex.decode(pi.incoming[0].wire)!
	for sample in pi.invalid {
		bad := hex.decode(sample.wire)!
		pipe_reject(bad, sample.name)
		mut both := first.clone()
		both << bad
		pipe_reject(both, 'Partial batch for ${sample.name}')
		mut fragmented := FrameReader{}
		mut refused := false
		for b in bad {
			result := fragmented.push([b]) or {
				refused = true
				break
			}
			assert result.len == 0
		}
		assert refused, 'Bytewise refusal for ${sample.name}'
	}
	for end in 1 .. first.len {
		mut reader := FrameReader{}
		assert reader.push(first[..end])!.len == 0
		if _ := reader.finish() {
			assert false, 'Accepted truncated frame'
		}
		assert reader.buffered_bytes() == 0
		if _ := reader.push(first[end..]) {
			assert false, 'Reused truncated reader'
		}
	}
	mut empty := FrameReader{}
	empty.finish()!
	if _ := empty.push(first) {
		assert false, 'Reused closed reader'
	}
}

fn test_pinned_pipe_size_limits() ! {
	pi := pipe_fixture()!
	assert pi.limits.len == 4
	header := '{"kind":"socket_send","socket":7}'
	for boundary in pi.limits {
		mut prefix := binary.big_endian_get_u32(u32(4 + boundary.header + boundary.body))
		prefix << binary.big_endian_get_u32(u32(boundary.header))
		if !boundary.accepted {
			// These refusals need no allocation for the declared body.
			pipe_reject(prefix, 'Oversized header or frame')
			continue
		}
		prefix << header.bytes()
		mut reader := FrameReader{}
		assert reader.push(prefix)!.len == 0
		block := []u8{len: 32768, init: 32}
		mut left := boundary.header - header.len + boundary.body
		for left > block.len {
			assert reader.push(block)!.len == 0
			left -= block.len
		}
		got := reader.push(block[..left])!
		assert got.len == 1
		assert got[0].kind == 'socket_send' && got[0].socket == 7
		assert got[0].bytes.len == boundary.body
		assert reader.buffer.cap <= max_pipe_frame + 4
		reader.finish()!
	}
}

fn test_pipe_rejects_ambiguous_or_excessive_json() {
	invalid := [u8(0xff)].bytestr()
	for raw in [
		r'{"kind":"write","k\u0069nd":"outdated"}',
		'{"kind":"write","unused":"' + invalid + '"}',
		'{"kind":"exit","code":1}{}',
		'{"kind":"socket_send","socket":18446744073709551617}',
		'{"kind":"socket_open","socket":1e309}',
		'{"kind":"socket_open","socket":01}',
		'{"kind":"outdated","more":' + '['.repeat(65) + '0' + ']'.repeat(65) + '}',
		'{"kind":"outdated","more":[' + '0,'.repeat(65536) + '0]}',
	] {
		pipe_reject(pipe_packet(raw, []), 'Unsafe header')
	}
	for message in [
		LauncherMessage{ kind: 'unknown' },
		LauncherMessage{ kind: 'input', data: invalid },
		LauncherMessage{ kind: 'socket_opened', socket: 9007199254740992 },
		LauncherMessage{ kind: 'reply', id: -9007199254740992 },
		LauncherMessage{ kind: 'attached', name: invalid },
	] {
		if _ := launcher_frame(message) {
			assert false, 'Invalid launcher message'
		}
	}
	if _ := start_frame(json2.Any(json2.null), invalid) {
		assert false, 'Invalid start text'
	}
}

fn test_pipe_reuses_storage_without_borrowing_payloads() ! {
	mut reader := FrameReader{}
	mut packet := pipe_packet('{"kind":"socket_send","socket":9}', [u8(0), 255, 128])
	original := reader.push(packet)!
	packet[packet.len - 1] = 4
	next := reader.push(packet)!
	assert original[0].bytes == [u8(0), 255, 128]
	assert next[0].bytes == [u8(0), 255, 4]
	text := reader.push(pipe_packet('{"kind":"write"}', 'abc'.bytes()))!
	reader.push(pipe_packet('{"kind":"write"}', 'xyz'.bytes()))!
	assert text[0].data == 'abc'
	reader.finish()!
}

fn test_pipe_launcher_limits_count_serialized_header_and_body() ! {
	// Large headers are legal only in the launcher's outgoing direction.
	reply := launcher_frame(LauncherMessage{ kind: 'reply', value: 'x'.repeat(max_pipe_header) })!
	assert binary.big_endian_u32_at(reply, 4) > u32(max_pipe_header)
	sample := LauncherMessage{ kind: 'attached', id: 1, name: 'fixture' }
	overhead := launcher_frame(sample)!.len - 4
	mut bytes := []u8{len: max_pipe_frame - overhead, cap: max_pipe_frame}
	wire := launcher_frame(LauncherMessage{ ...sample, bytes: bytes })!
	assert wire.len == max_pipe_frame + 4
	assert binary.big_endian_u32(wire) == u32(max_pipe_frame)
	bytes << u8(7)
	if _ := launcher_frame(LauncherMessage{ ...sample, bytes: bytes }) {
		assert false, 'Accepted oversized launcher frame'
	}
	mut reader := FrameReader{}
	assert reader.push([u8(0)])!.len == 0
	// A single chunk over the call budget must fail before buffering it.
	oversized := []u8{len: max_pipe_frame + 5}
	if _ := reader.push(oversized) {
		assert false, 'Accepted oversized chunk'
	} else {
		assert err.msg() == 'Terminal pipe chunk too large'
	}
}

fn test_pipe_caps_one_batch_of_small_frames() {
	mut reader := FrameReader{}
	batch := pipe_packet('{"kind":"exit"}', []).repeat(max_link_items + 1)
	if _ := reader.push(batch) {
		assert false, 'Accepted an unbounded message batch'
	} else {
		assert err.msg() == 'Terminal message batch too large'
	}
	assert reader.buffered_bytes() == 0
}
