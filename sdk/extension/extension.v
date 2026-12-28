module extension

import encoding.utf8
import json2
import os

pub enum Kind {
	tool
	connector
	exporter
}

const max_bytes = 65536

struct Reply[T] {
	protocol int = 1
	name     string
	output   T
}

// Read one LF-terminated frame. A fixed buffer bounds malformed requests too.
fn read_request(input os.File) !string {
	mut line := []u8{len: max_bytes + 2}
	n := input.read_bytes_with_newline(mut line)!
	if n == 0 || line[n - 1] != `\n` {
		return error('Missing or oversized extension request')
	}
	mut extra := []u8{len: 1}
	if input.read_bytes_with_newline(mut extra)! != 0 {
		return error('Expected a single extension request')
	}
	return line[..n - 1].bytestr().trim_string_right('\r')
}

// respond checks a single request and calls the typed handler. The launcher
// checks the registered input and output schemas independently of the worker.
pub fn respond[I, O](body string, kind Kind, name string, handle fn (I) !O) !string {
	$if I !is $struct || O !is $struct {
		$compile_error('Extension inputs and outputs must be structs')
	}
	if body.len > max_bytes || body.contains_any('\r\n') || !utf8.validate_str(body) {
		return error('Invalid extension request')
	}
	frame := json2.decode[map[string]json2.Any](body, strict: true)!
	if frame.len != 4 || json2.encode(frame['protocol']!) != '1' || frame['name']! != json2.Any(name)
		|| frame['kind']! != json2.Any(kind.str()) || frame['input']! !is map[string]json2.Any {
		return error('Unexpected extension request')
	}
	model := kind == .tool && model_name(name)
	if model {
		check_model_members(body, true)!
		check_prompt_cache(frame['input']!.as_map())!
		// Check preloaded declarations before handing them to a worker,
		// even if its handler answers without making a tool call.
		if context := frame['input']!.as_map()['context'] {
			if context is map[string]json2.Any && 'initialToolCount' in context {
				read_turn(context)!
			}
		}
	}
	// json2 checks each required field and its type. Check the top-level
	// count as well so undeclared arguments fail before the handler runs.
	mut fields := 0
	$for field in I.fields {
		fields++
	}
	if frame['input']!.as_map().len != fields {
		return error('Unexpected extension arguments')
	}
	input := json2.decode_any[I](frame['input']!, strict: true)!
	output := handle(input) or {
		if model && err is ProposedRead {
			return call_frame(name, frame['input']!.as_map(), err.call)!
		}
		if model && err is ModelFailure {
			return failure_frame(name, err)!
		}
		return err
	}
	return encode_reply[O](name, output)!
}

fn encode_reply[O](name string, output O) !string {
	reply := json2.encode(Reply[O]{ name: name, output: output }, escape_unicode: true)
	if reply.len > max_bytes {
		return error('Extension reply too large')
	}
	return reply
}

// serve handles one request on stdin. Keep stdout exclusively for the reply.
pub fn serve[I, O](kind Kind, name string, handle fn (I) !O) ! {
	body := read_request(os.stdin())!
	reply := respond[I, O](body, kind, name, handle)!
	write_reply(reply)!
}

fn write_reply(reply string) ! {
	mut output := os.stdout()
	if output.write_string(reply)! != reply.len { return error('Incomplete extension reply') }
	output.flush()
}
