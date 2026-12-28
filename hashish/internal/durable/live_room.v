module durable

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2
import time

// This bit follows the same writer fence as a text preview. The change
// notice contains no private payload and has no answer ordinal.
pub fn preview_thinking(root string, product string, actor string, id string, task_id string, lease string) ! {
	checkpoint(root, product, actor, id, task_id, .thinking, lease, {}, false, 0)!
}

struct StepReader {
	actor string
	check fn (map[string]json2.Any) bool = deny_steps
}

fn deny_steps(_ map[string]json2.Any) bool {
	return false
}

// The engine rechecks the original request, provider, permissions and
// context. No other reader, search or export gets the activity rows.
pub fn read_with_steps(root string, product string, id string, actor string, check fn (map[string]json2.Any) bool) !json2.Any {
	validate_actor(actor)!
	return read_room(root, product, id, true, StepReader{actor, check})!
}

fn (reader StepReader) rows(task map[string]json2.Any, archived bool) ?json2.Any {
	if reader.actor == '' || archived || str_field(task, 'actor') != reader.actor
		|| ('streamThinking' !in task && 'toolPartial' !in task) {
		return none
	}
	allowed := reader.check(task)
	now := time.now().unix_milli()
	until := check_task_lease(task, reader.actor, str_field(task, 'lease'), now) or { return none }
	if !contracts.live_view(reader.actor == str_field(task, 'actor'), allowed, str_field(task, 'status') == 'running',
		str_field(task, 'kind') == 'generation', archived, until, now) {
		return none
	}
	mut blocks := []ProviderBlock{}
	if field(task, 'streamThinking') == json2.Any(true) {
		blocks << ProviderBlock{ kind: 'thinking', text: 'active' }
	}
	if 'preview' in task {
		blocks << ProviderBlock{ kind: 'text', text: str_field(field(task, 'preview').as_map(), 'text') }
	}
	if 'toolPartial' in task {
		part := checked_prefix(task, field(task, 'toolPartial').as_map()) or { return none }
		// Raw provider call IDs stay inside the checkpoint history. At
		// most one call is pending per catalog round.
		round := field(task, 'toolHistory').as_array().len + int('toolIntent' in task)
		blocks << ProviderBlock{ kind: 'toolcall', id: 'call:' + round.str(), name: part.name }
	}
	// Room rows belong to the task and its attempt. Never repeat the
	// preview text in a second field or forward tool argument fragments.
	mut view := live_rows(blocks, field(task, 'attempt').i64(), true)
	view.delete('text')
	return json2.Any(view)
}
