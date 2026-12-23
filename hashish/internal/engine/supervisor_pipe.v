module engine

import hashish.internal.chord
import hashish.internal.model { encode, field, parse_json, str_field }
import hashish.internal.nativeprocess
import hashish.internal.roomfs
import json2
import os

struct SupervisorRequest {
	kind string
	id   string
}

// A caller may name a room and an operation only. Count member separators
// before decoding to reject repeated keys. Every valid value is a simple
// string with no colon, nested object or array.
fn supervisor_command(line string) !SupervisorRequest {
	if line.len > 512 || line.count('{') != 1 || line.contains('[') {
		return error('Invalid supervisor input')
	}
	raw := parse_json(line)!
	if raw !is map[string]json2.Any { return error('Expected a supervisor message') }
	body := raw.as_map()
	kind := str_field(body, 'kind')
	id := str_field(body, 'id')
	if line.count(':') == body.len {
		if kind == 'shutdown' && body.len == 1 { return SupervisorRequest{kind, ''} }
		if kind in ['hold', 'release', 'stop', 'retry', 'status'] && body.len == 2 && roomfs.valid_room(id) {
			return SupervisorRequest{kind, id}
		}
	}
	return error('Unsupported supervisor message')
}

struct SupervisorInput {
mut:
	buffer string
}

fn (mut input SupervisorInput) next() !SupervisorRequest {
	if !input.buffer.contains('\n') {
		chunk, eof := nativeprocess.link_input()!
		if eof {
			if input.buffer != '' { return error('Truncated supervisor message') }
			return SupervisorRequest{'shutdown', ''}
		}
		input.buffer += chunk
	}
	end := input.buffer.index('\n') or {
		if input.buffer.len > 512 { return error('Oversized supervisor message') }
		return SupervisorRequest{}
	}
	line := input.buffer[..end]
	input.buffer = input.buffer[end + 1..]
	return supervisor_command(line)!
}

fn supervisor_emit(message map[string]json2.Any) ! {
	mut output := os.stdout()
	output.writeln(encode(json2.Any(message)))!
	output.flush()
}

fn supervisor_denied(id string) ! {
	supervisor_emit({
		'kind': json2.Any('denied')
		'id':   id
	})!
}

fn supervisor_state(id string, view chord.WorkerView) json2.Any {
	return {
		'kind':       json2.Any('state')
		'id':         id
		'holds':      view.holds
		'status':     if view.status == .empty { 'stopped' } else { view.status.str() }
		'idle':       view.idle
		'generation': view.generation
	}
}

// A child running brokered tasks has no loaded script set and cannot
// request a change in authority. Never echo child output to the controller.
struct ChildReport {
	kind chord.WorkerEventKind
	idle bool
}

fn child_report(line string) !ChildReport {
	if line.len > 2048 || line.count('{') > 5 || line.count('[') > 5 {
		return error('Oversized worker report')
	}
	raw := parse_json(line)!
	message := chord.control_of(raw) or { return error('Missing worker control') }
	if raw.as_map().len != 1 || message !is map[string]json2.Any {
		return error('Invalid worker report')
	}
	body := message.as_map()
	kind := str_field(body, 'kind')
	if kind == 'started' && body.len == 1 && line.count(':') == 2 {
		return ChildReport{.started, false}
	}
	if kind == 'fatal' { return ChildReport{.fatal, false} }
	idle := field(body, 'idle')
	if idle is bool {
		if kind == 'idle' && body.len == 2 && line.count(':') == 3 {
			return ChildReport{.idle, idle.bool()}
		}
		if kind == 'ready' && body.len == 4 && line.count(':') == 11
			&& field(body, 'runs') == json2.Any(map[string]json2.Any{})
			&& field(body, 'report') == chord.crossed_report(chord.WorkerReport{})! {
			return ChildReport{.ready, idle.bool()}
		}
	}
	return error('Unexpected worker report')
}

struct ChildOutput {
mut:
	buffer string
}

fn (mut output ChildOutput) receive(chunk string) ![]ChildReport {
	if chunk.len > 4096 { return error('Invalid worker read size') }
	output.buffer += chunk
	mut reports := []ChildReport{}
	for {
		end := output.buffer.index('\n') or { break }
		if reports.len == 16 { return error('Unexpected worker output backlog') }
		reports << child_report(output.buffer[..end])!
		output.buffer = output.buffer[end + 1..]
	}
	if output.buffer.len > 2048 { return error('Oversized worker report') }
	return reports
}
