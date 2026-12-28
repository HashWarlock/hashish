module durable

// A projection for owners that commit an input and their domain event
// in one Chord transaction. Only dispatch calls external code. Rebuilding
// this value from inputs and recorded replies performs no callbacks.
import hashish.internal.model
import json2

pub struct EmbeddedTurn {
	state TurnState
}

pub fn embedded_turn() !EmbeddedTurn {
	return EmbeddedTurn{TurnState{ queue: inbox_snapshot(1, [])! }}
}

pub fn (t EmbeddedTurn) phase() int {
	return t.state.phase()
}

pub fn (t EmbeddedTurn) run() i64 {
	return t.state.run
}

pub fn (t EmbeddedTurn) submit(host TurnHost, request string, text string) !EmbeddedTurn {
	b := turn_bind(host, [])!
	draft := b.reduce(t.state, 'submit', {
		'requestId': json2.Any(request)
		'content':   text
		'mode':      if t.state.requests.len == 0 { 'reject' } else { 'followUp' }
	})!
	return EmbeddedTurn{draft.state}
}

pub fn (t EmbeddedTurn) dispatch(host TurnHost, tools []TurnTool) !string {
	b := turn_bind(host, tools)!
	if !b.allowed() || t.phase() !in [1, 2] { return error(turn_invalid) }
	value := b.dispatch(t.state)!
	return model.encode(value)
}

pub fn (t EmbeddedTurn) apply_reply(host TurnHost, tools []TurnTool, text string) !EmbeddedTurn {
	b := turn_bind(host, tools)!
	if t.phase() !in [1, 2] { return error(turn_invalid) }
	raw := model.parse_json(text)!
	if model.encode(raw) != text { return error(turn_invalid) }
	next := b.reduce(t.state, if t.phase() == 1 { 'model' } else { 'tools' }, raw)!.state
	return EmbeddedTurn{next}
}

pub fn (t EmbeddedTurn) pending_calls() []json2.Any {
	return t.state.calls.map(tail_snapshot(it.block()))
}

pub fn (t EmbeddedTurn) answer(request string) !string {
	for item in t.state.requests {
		if item.key != request || item.answer <= 0 { continue }
		for entry in t.state.entries {
			if query_id(entry.as_map(), 'id')! != item.answer { continue }
			msg := model.field(entry.as_map(), 'model').as_array()[0] or { return error(turn_invalid) }
			block := model.field(msg.as_map(), 'content').as_array()[0] or { return error(turn_invalid) }
			return model.str_field(block.as_map(), 'text')
		}
	}
	return error(turn_invalid)
}
