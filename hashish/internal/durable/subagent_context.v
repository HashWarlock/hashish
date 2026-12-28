module durable

import hashish.internal.model
import json2

// Fork at the last visible entry before the parent's active turn.
// Parent notes, queued messages and the turn currently delegating are
// absent. Require independent approval of the snapshot on every use.
pub fn (s Subagents) spawn_fork(request string, options SubagentOptions, parent TurnSession) !SubagentView {
	r := s.owner
	host := r.binding.host
	if !parent.review_target(r.root, host.product, host.room) { return error(sub_unavailable) }
	prior := parent.subagent_context()!
	return s.spawn_with_history(request, options, prior)!
}

fn (s TurnSession) subagent_context() !string {
	mut parent := s.owner
	parent.gate.lock()
	defer { parent.gate.unlock() }
	if parent.closing || !parent.bindings.allowed() || !parent.bindings.host.authorize('fork', 'subagent') {
		return error(sub_unavailable)
	}
	state := parent.state
	mut first := i64(0)
	for item in state.requests {
		if state.run > 0 && item.run == state.run && item.entry > 0 && (first == 0 || item.entry < first) {
			first = item.entry
		}
	}
	mut messages := []json2.Any{}
	for entry in state.entries {
		if first == 0 || model.field(entry.as_map(), 'id').i64() >= first { break }
		visible := model.field(entry.as_map(), 'model')
		if visible is []json2.Any { messages << visible }
	}
	if messages.len > 64 { return error(sub_unavailable) }
	text := model.encode(messages)
	if text.len > 24576 { return error(sub_unavailable) }
	return text
}

// A reduced child allowlist cannot pick up prior results of a disallowed
// tool by asking for a fork. Only direct tools have a verifiable identity
// on a historical turn entry.
fn sub_prior(snapshot string, scope SubScope) ![]json2.Any {
	if snapshot.len > 24576 { return error(sub_unavailable) }
	parsed := model.parse_json(snapshot)!
	if parsed !is []json2.Any || parsed.len > 64 || model.encode(parsed) != snapshot {
		return error(sub_unavailable)
	}
	direct := scope.tools.filter(it.namespace == '').map(it.name)
	for message in parsed.as_array() {
		if message !is map[string]json2.Any { return error(sub_unavailable) }
		row := message.as_map()
		match model.str_field(row, 'role') {
			'user' {}
			'assistant' {
				blocks := model.field(row, 'content')
				if blocks !is []json2.Any { return error(sub_unavailable) }
				for block in blocks.as_array() {
					if block !is map[string]json2.Any { return error(sub_unavailable) }
					data := block.as_map()
					kind := model.str_field(data, 'type')
					if kind != 'text' && (kind != 'toolCall' || model.str_field(data, 'name') !in direct) {
						return error(sub_unavailable)
					}
				}
			}
			'toolResult' {
				if model.str_field(row, 'toolName') !in direct { return error(sub_unavailable) }
			}
			else { return error(sub_unavailable) }
		}
	}
	return parsed.as_array()
}
