module durable

// One in-memory stream per provider request. Shared handles serialize
// access. A malformed frame or a lost grant invalidates the partial.
import hashish.internal.contracts
import hashish.internal.model { encode, field, render, str_field, valid_model_id }
import hashish.internal.security { outcome_matches }
import json2
import sync

@[noinit]
pub struct ProviderStream {
	state &ProviderState
}

struct ProviderState {
	provider  string
	model     string
	authorize fn (string, string) bool @[required]
mut:
	gate   &sync.Mutex = sync.new_mutex()
	phase  int
	next   int
	bytes  int
	reason string = 'pending'
	blocks []ProviderBlock
	display_at i64 = -1
	committed bool
}

// The host supplies a short, non-reentrant grant check. Only provider
// summaries explicitly released for this caller belong in thinking blocks.
pub fn open_provider_stream(provider string, model_id string, authorize fn (string, string) bool) !ProviderStream {
	if !task_label(provider) || !valid_model_id(model_id) { return error(stream_invalid) }
	state := &ProviderState{ provider: provider, model: model_id, authorize: authorize }
	if !state.allowed() { return error(stream_invalid) }
	return ProviderStream{state}
}

fn (p &ProviderState) allowed() bool {
	id := p.provider + '/' + p.model
	if !p.authorize('model', id) || !p.authorize('progress', id) { return false }
	for block in p.blocks {
		if block.kind == 'thinking' && !p.authorize('thinking', id) { return false }
		if block.kind == 'toolcall' && !p.authorize('tool', block.name) { return false }
	}
	return true
}

fn (mut p ProviderState) invalidate() {
	p.phase = -1
	p.blocks = []
	p.bytes = 0
}

pub fn (s ProviderStream) close() {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	p.invalidate()
}

fn (p &ProviderState) message(reason string) json2.Any {
	return {
		'role':       json2.Any('assistant')
		'provider':   p.provider
		'model':      p.model
		'stopReason': reason
		'content':    p.blocks.map(it.value())
	}
}

fn (mut p ProviderState) finish(row map[string]json2.Any) ! {
	query_keys(row, ['sequence', 'type', 'reason', 'message'])!
	reason := str_field(row, 'reason')
	if reason !in ['stop', 'length', 'toolUse', 'deferred'] { return error(stream_invalid) }
	message := query_object(row, 'message')!
	bound := str_field(message, 'provider') == p.provider && str_field(message, 'model') == p.model
	matches := render(p.message(reason), .canonical) == render(message, .canonical)
	if !contracts.provider_complete(bound, p.blocks.all(it.ended), matches,
		p.blocks.any(it.kind == 'toolcall'), reason == 'toolUse', p.allowed()) {
		return error(stream_invalid)
	}
	p.reason = reason
}

fn (mut p ProviderState) receive(frame json2.Any) ! {
	mut budget := JsonlBudget{ bytes: 65536, values: 4096 }
	if frame !is map[string]json2.Any || !budget.accepts(frame, 0) || encode(frame).len > 65536
		|| !outcome_matches('noCredentials', json2.Any(json2.null), frame) {
		return error(stream_invalid)
	}
	row := frame.as_map()
	n := query_id(row, 'sequence')!
	if n < 0 || n >= 4096 { return error(stream_invalid) }
	event := str_field(row, 'type')
	code := match event {
		'start' { 1 }
		'done' { 3 }
		'error' { 4 }
		else { 2 }
	}
	next := contracts.provider_phase(p.phase, code, p.allowed(), p.next, int(n))
	if next < 0 { return error(stream_invalid) }
	match code {
		1 {
			query_keys(row, ['sequence', 'type', 'provider', 'model'])!
			if str_field(row, 'provider') != p.provider || str_field(row, 'model') != p.model {
				return error(stream_invalid)
			}
		}
		2 { p.update(event, row)! }
		3 { p.finish(row)! }
		4 {
			query_keys(row, ['sequence', 'type', 'reason'])!
			reason := str_field(row, 'reason')
			if reason !in ['error', 'aborted'] { return error(stream_invalid) }
			p.reason = reason
		}
		else { return error(stream_invalid) }
	}
	if !p.allowed() { return error(stream_invalid) }
	p.phase = next
	p.next++
}

// Supply normalized events in wire order. A late frame cannot change
// an accepted terminal response.
pub fn (s ProviderStream) push(frame json2.Any) ! {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	if p.phase !in [0, 1] { return error(stream_invalid) }
	p.receive(frame) or {
		p.invalidate()
		return error(stream_invalid)
	}
}

// A detached private preview. This API never writes it to a transcript.
pub fn (s ProviderStream) snapshot() !json2.Any {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	if p.phase <= 0 { return error(stream_invalid) }
	if !p.allowed() {
		p.invalidate()
		return error(stream_invalid)
	}
	return p.message(p.reason)
}

// A model callback can pass this answer to a TurnHost. Keep summaries,
// failures, unfinished blocks and tool suggestions out of shared text.
pub fn (s ProviderStream) answer() !json2.Any {
	mut p := s.state
	p.gate.lock()
	defer { p.gate.unlock() }
	allowed := p.phase >= 0 && p.allowed()
	if !allowed {
		p.invalidate()
		return error(stream_invalid)
	}
	mut pieces := []string{}
	for block in p.blocks {
		if contracts.provider_answer(p.phase, p.reason == 'stop', allowed, block.kind == 'text') {
			pieces << block.text
		}
	}
	result := pieces.join('')
	if !turn_text(result) || !text_ok(result, 2048, true) { return error(stream_invalid) }
	return {
		'answer': json2.Any(result)
	}
}
