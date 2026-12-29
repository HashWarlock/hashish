module durable

// Pi SDK adapter for one private call. The host owns authentication,
// credentials and vendor transport. Only released status summaries may
// enter this stream. The adapter never publishes or dispatches a tool.
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2
import sync

pub struct PiBinding {
pub:
	provider string
	api      string
	model_id string
}

pub struct PiReceipt {
pub:
	binding  PiBinding
	reason   string
	reported bool
	usage    Usage
}

@[noinit]
pub struct PiCall {
	state &PiState
}

struct PiState {
	binding   PiBinding
	kind      int
	key       string
	authorize fn (string, string) bool @[required]
	stream    ProviderStream
mut:
	gate          &sync.Mutex = sync.new_mutex()
	stage         int
	next          int
	reason        string
	model_usage   UsageState
	probabilities map[string]f64
}

pub fn start_pi_call(b PiBinding, authorize fn (string, string) bool) !PiCall {
	mode := pi_binding(b.provider, b.api)
	if mode == 0 || !valid_name(b.provider) || !valid_name(b.api) || !valid_model(b.model_id)
		|| !authorize('api', b.provider + '/' + b.api) || !authorize('usage', b.provider + '/' + b.model_id) {
		return error(stream_invalid)
	}
	return PiCall{&PiState{
		binding:   b
		kind:      mode
		key:       b.provider + '/' + b.model_id
		authorize: authorize
		stream:    open_provider_stream(b.provider, b.model_id, authorize)!
	}}
}

fn (p &PiState) current() bool {
	return p.authorize('api', p.binding.provider + '/' + p.binding.api) && p.authorize('model', p.key)
		&& p.authorize('progress', p.key) && p.authorize('usage', p.key)
}

fn (mut p PiState) invalidate() {
	p.stage = -1
	p.stream.close()
	p.model_usage = UsageState{}
	p.probabilities.clear()
	p.reason = ''
}

pub fn (s PiCall) close() {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	p.invalidate()
}

fn (p &PiState) matches(message map[string]json2.Any) bool {
	return contracts.pi_identity(str_field(message, 'provider') == p.binding.provider,
		str_field(message, 'api') == p.binding.api, str_field(message, 'model') == p.binding.model_id,
		str_field(message, 'role') == 'assistant', p.kind == 2)
}

// Select fields explicitly. The SDK's partial message is a mutable view,
// never the authority for final text. IDs come from the open tool block.
fn (p &PiState) forward(event string, packet map[string]json2.Any, msg map[string]json2.Any) ! {
	mut frame := {
		'type':     json2.Any(event)
		'sequence': json2.Any(p.next)
	}
	match event {
		'start' {
			frame['provider'] = p.binding.provider
			frame['model'] = p.binding.model_id
		}
		'error' { frame['reason'] = field(packet, 'reason') }
		'done' {
			frame['reason'] = field(packet, 'reason')
			mut answer := map[string]json2.Any{}
			for key in ['role', 'model', 'provider', 'stopReason', 'content'] {
				answer[key] = field(msg, key)
			}
			frame['message'] = answer
		}
		else {
			index := query_id(packet, 'contentIndex')!
			if index < 0 || index >= 32 { return error(stream_invalid) }
			frame['contentIndex'] = index
			if event in ['toolcall_start', 'thinking_start'] {
				content := field(msg, 'content')
				if content !is []json2.Any || index >= content.as_array().len {
					return error(stream_invalid)
				}
				block := content.as_array()[int(index)]
				if block !is map[string]json2.Any { return error(stream_invalid) }
				b := block.as_map()
				if event == 'toolcall_start' {
					if str_field(b, 'type') != 'toolCall' { return error(stream_invalid) }
					frame['id'] = field(b, 'id')
					frame['name'] = field(b, 'name')
				} else {
					if str_field(b, 'type') != 'thinking' { return error(stream_invalid) }
					if 'redacted' in b { frame['redacted'] = field(b, 'redacted') }
				}
			} else if event.ends_with('_delta') {
				frame['delta'] = field(packet, 'delta')
			} else if event == 'toolcall_end' {
				frame['toolCall'] = field(packet, 'toolCall')
			} else if event.ends_with('_end') {
				frame['content'] = field(packet, 'content')
			}
		}
	}
	p.stream.push(frame)!
}

fn (mut p PiState) receive(sequence int, data json2.Any) ! {
	mut budget := JsonlBudget{ bytes: 65536, values: 4096 }
	if data !is map[string]json2.Any || !budget.accepts(data, 0) || encode(data).len > 65536 {
		return error(stream_invalid)
	}
	packet := data.as_map()
	classifier := 'answers' in packet && 'type' !in packet
	if !contracts.pi_input(p.kind, classifier, p.current(), p.stage !in [0, 1], p.next, sequence) {
		return error(stream_invalid)
	}
	event := str_field(packet, 'type')
	terminal := classifier || event in ['done', 'error']
	key := if event == 'done' {
		'message'
	} else if event == 'error' {
		'error'
	} else {
		'partial'
	}
	msg := if classifier { packet } else { query_object(packet, key)! }
	bound := p.matches(msg)
	if !bound { return error(stream_invalid) }
	reason := str_field(msg, 'stopReason')
	failed := terminal && reason in ['error', 'aborted']
	if classifier {
		if 'role' in msg || reason !in ['stop', 'error', 'aborted'] { return error(stream_invalid) }
		if !failed { p.probabilities = pi_answers(msg)! }
	} else {
		if terminal && (str_field(packet, 'reason') != reason || (event == 'error') != failed) {
			return error(stream_invalid)
		}
		p.forward(event, packet, msg)!
	}
	has_usage := 'usage' in msg
	if terminal && has_usage {
		u := pi_usage(query_object(msg, 'usage')!)!
		p.model_usage.record(.models, p.key, u)!
	}
	stage := contracts.pi_settle(bound, p.current(), p.stage >= 2, terminal, failed, has_usage || classifier)
	if stage == 0 { return error(stream_invalid) }
	if terminal { p.reason = reason }
	p.stage = stage
	p.next++
}

// Consecutive zero-based events, or a single classifier result at zero.
pub fn (s PiCall) push(sequence int, packet json2.Any) ! {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	if p.stage !in [0, 1] { return error(stream_invalid) }
	p.receive(sequence, packet) or {
		p.invalidate()
		return error(stream_invalid)
	}
}

pub fn (s PiCall) receipt() !PiReceipt {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	allowed := p.current()
	if !allowed { p.invalidate() }
	if !contracts.pi_export(allowed, p.stage, false, p.stage >= 2) {
		return error(stream_invalid)
	}
	reported := p.key in p.model_usage.models
	return PiReceipt{p.binding, p.reason, reported, p.model_usage.models[p.key] or { Usage{} }}
}

pub fn (s PiCall) snapshot() !json2.Any {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	allowed := p.current()
	if !allowed { p.invalidate() }
	if p.kind != 1 || p.stage !in [1, 2] { return error(stream_invalid) }
	return p.stream.snapshot()!
}

pub fn (s PiCall) answer() !json2.Any {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	allowed := p.current()
	if !allowed { p.invalidate() }
	if !contracts.pi_export(allowed, p.stage, true, p.stage >= 2) {
		return error(stream_invalid)
	}
	if p.kind == 1 { return p.stream.answer()! }
	mut result := map[string]json2.Any{}
	for k, v in p.probabilities { result[k] = v }
	return result
}
