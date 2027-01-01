module durable

// A committed event describes one change to one keyed call. The entire
// projection is derived again on open, without executing a tool or validator.
import hashish.internal.contracts
import hashish.internal.model { digest, field, str_field, valid_digest }
import json2

struct CodeState {
mut:
	seq        i64 = 2
	program    CodeProgram
	phase      int
	started    i64
	updated    i64
	wake       i64
	resolution string
	saved_safe bool
	values     []json2.Any
	result     json2.Any = json2.null
	message    string
}

fn (s CodeState) active() bool {
	return s.phase in 1 .. 5
}

fn (s CodeState) key() string {
	return 'c' + (s.values.len + 1).str()
}

fn (s CodeState) args() !json2.Any {
	call := s.program.plan.calls[s.values.len] or { return error(code_invalid) }
	args := call.args.evaluate(s.values)!
	if args !is map[string]json2.Any || !task_value(args) { return error(code_invalid) }
	return args
}

fn (s CodeState) elapsed(at i64) !bool {
	status := contracts.code_time(s.started, s.updated, at, s.program.plan.timeout)
	if status < 0 { return error(code_invalid) }
	return status == 1
}

fn (s CodeState) view(registry CodeRegistry) json2.Any {
	status := ['empty', 'running', 'waiting', 'running', 'running', 'completed', 'failed'][s.phase]
	mut out := {
		'status':    json2.Any(status)
		'sequence':  s.seq
		'request':   s.program.request
		'journaled': s.values.len
	}
	if s.active() {
		out['key'] = s.key()
		out['tool'] = registry.tools[s.program.tools[s.values.len]].name
		if s.program.plan.timeout != 0 { out['deadline'] = s.started + s.program.plan.timeout }
		if s.wake != 0 {
			out['status'] = 'sleeping'
			out['until'] = s.wake
		}
		if s.phase == 2 {
			out['arguments'] = tail_snapshot(s.args() or { return json2.null })
		}
	} else if s.phase == 5 {
		out['result'] = tail_snapshot(s.result)
		display := s.program.plan.display
		if display > 0 && display <= s.values.len {
			row := s.values[display - 1].as_map()
			images := field(row, 'images')
			if str_field(row, 'stopReason') == 'stop' && images is []json2.Any && images.as_array().len > 0 {
				out['images'] = tail_snapshot(images)
			}
		}
	} else if s.phase == 6 {
		out['error'] = s.message
	}
	return out
}

fn (mut s CodeState) fail(reason string, catchable bool) {
	s.phase = 6
	s.message = reason
	if catchable && s.program.plan.caught {
		s.phase = 5
		s.result = s.program.plan.prefix + reason
	}
}

fn (mut s CodeState) settle(key string, value json2.Any) ! {
	count := s.program.plan.calls.len
	next := contracts.code_cursor(s.values.len, count, s.phase == 4,
		key == s.key(), s.values.len >= count)
	if next < 1 || !task_value(value) { return error(code_invalid) }
	s.values << tail_snapshot(value)
	s.saved_safe = false
	s.phase = 1
	if next == count {
		result := s.program.plan.result.evaluate(s.values) or {
			s.fail('Script field unavailable', true)
			return
		}
		if !task_value(result) {
			s.fail('Script result too large', false)
			return
		}
		s.phase = 5
		s.result = result
	}
}

fn code_record(id i64, data json2.Any) []json2.Any {
	return [json2.Any({
		'type':  json2.Any('entry')
		'value': {
			'kind':           json2.Any('vroom.code')
			'id':             id
			'conversationId': 1
			'data':           data
		}
	})]
}

// Compile once per submission and again on recovery. The binding includes
// the exact source, owner, request, room, installed versions and call rights.
fn (r CodeRegistry) start_code(s CodeState, at i64, input json2.Any) !(CodeState, []json2.Any) {
	if s.phase != 0 || at <= 0 || at > jsonl_safe_max - 2147483647 || input !is map[string]json2.Any {
		return error(code_invalid)
	}
	obj := input.as_map()
	p := r.compile(str_field(obj, 'request'), str_field(obj, 'name'), field(obj, 'arguments'))!
	store_same(input, p.input)!
	next := CodeState{ seq: s.seq + 1, program: p, phase: 1, started: at, updated: at }
	return next, code_record(s.seq, {
		'op':      json2.Any('start')
		'at':      at
		'input':   p.input
		'binding': p.binding
	})
}

// Validation of a stored transition depends only on committed data. With a
// new host, fresh execution authority is decided separately in code_session.v.
fn (r CodeRegistry) reduce_code(s CodeState, at i64, op string, key string, payload json2.Any) !(CodeState, []json2.Any) {
	if !s.active() || key != s.key() || at > jsonl_safe_max || s.seq >= 80 {
		return error(code_invalid)
	}
	expired := s.elapsed(at)!
	if (op == 'expire') != expired { return error(code_invalid) }
	tool := r.tools[s.program.tools[s.values.len]]
	mut next := CodeState{ ...s, seq: s.seq + 1, updated: at, values: s.values.clone() }
	mut event := {
		'binding': json2.Any(s.program.binding)
		'op':      op
		'key':     key
		'at':      at
		'tool':    tool.name
	}
	if op !in ['invalid', 'expire', 'abort'] {
		event['arguments'] = digest(s.args()!)
	}
	match op {
		'sleep', 'connect', 'missing' {
			if s.phase != 1 || tool.connection == none || s.resolution != '' {
				return error(code_invalid)
			}
			if op == 'sleep' {
				if contracts.mcp_wait(1, at, s.wake) != 1 { return error(code_invalid) }
				next.wake = contracts.mcp_wait_until(at, s.wake)
				if next.wake == 0 { return error(code_invalid) }
			} else if op == 'connect' {
				if contracts.mcp_wait(2, at, s.wake) != 3 || payload !is string || !valid_digest(payload) {
					return error(code_invalid)
				}
				event['value'] = payload
				next.resolution = payload.str()
				next.wake = 0
			} else {
				next.fail('Tool ' + tool.name + ' is not available', true)
			}
		}
		'park' {
			if !tool.gated || s.phase != 1 { return error(code_invalid) }
			next.phase = 2
		}
		'answer' {
			if s.phase != 2 || payload !is bool { return error(code_invalid) }
			event['value'] = payload
			if payload.bool() {
				next.phase = 3
			} else {
				next.fail('Tool ' + tool.name + ' was denied', true)
			}
		}
		'intent' {
			if tool.connection != none && (s.resolution == '' || s.wake != 0 || payload != json2.Any(false)) {
				return error(code_invalid)
			}
			if s.phase != (if tool.gated { 3 } else { 1 }) || payload !is bool {
				return error(code_invalid)
			}
			event['value'] = payload
			next.saved_safe = payload.bool()
			next.phase = 4
		}
		'result' {
			next.settle(key, payload)!
			event['value'] = payload
		}
		'failed', 'interrupted' {
			if s.phase != 4 { return error(code_invalid) }
			if op == 'interrupted' {
				next.fail('Tool ' + tool.name + ' was interrupted and may have partially run', true)
			} else {
				next.fail('Tool ' + tool.name + ' failed', true)
			}
		}
		'invalid' { next.fail('Invalid tool arguments', true) }
		'abort' { next.fail('Script aborted', false) }
		'expire' { next.fail('Script timed out', false) }
		else { return error(code_invalid) }
	}
	return next, code_record(s.seq, event)
}
