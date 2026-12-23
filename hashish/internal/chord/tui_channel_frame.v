module chord

// Native send side of the inert bridge in Chord src/node/tui/sandbox.ts.
// Match the launcher's FrameReader. Bodies hold text or raw bytes. Request
// headers contain only the fields specified by the bridge protocol.
import encoding.binary
import json2

fn request_fields(request BridgeRequest) !map[string]json2.Any {
	mut fields := {
		'kind': json2.Any(request.kind)
	}
	match request.kind {
		'fetch', 'attach' { fields['path'] = request.path }
		'copy' { fields['text'] = request.text }
		'open' { fields['url'] = request.url }
		'base' {}
		else { return error('Unknown terminal request') }
	}
	return fields
}

pub fn sandbox_frame(message SandboxMessage) ![]u8 {
	mut header := {
		'kind': json2.Any(message.kind)
	}
	match message.kind {
		'write' { return pipe_frame(header, pipe_text(message.data)!) }
		'socket_open', 'socket_send', 'socket_close' {
			header['socket'] = pipe_number(message.socket)!
			if message.kind == 'socket_send' { return pipe_frame(header, message.bytes) }
		}
		'request' {
			header['id'] = pipe_number(message.id)!
			header['request'] = request_fields(message.request)!
		}
		'outdated' {}
		'failed' { header['message'] = message.message }
		'exit' { header['code'] = pipe_number(message.code)! }
		else { return error('Unknown terminal message') }
	}
	// A control character may expand to six ASCII characters in JSON.
	json_budget(header, 0, max_pipe_header)!
	frame := pipe_frame(header, [])!
	if binary.big_endian_u32_at(frame, 4) > u32(max_pipe_header) {
		return error('Terminal header too large')
	}
	return frame
}
