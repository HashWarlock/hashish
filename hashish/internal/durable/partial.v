module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { ToolPrefix, argument_snapshot, field, str_field }
import hashish.internal.security { outcome_matches }
import json2

const invalid_partial = 'Invalid private tool checkpoint'

// The request id is supplied by the host, never by a progress frame.
pub fn preview_tool(root string, product string, actor string, id string, task_id string,
	lease string, request string, p ToolPrefix) ! {
	checkpoint(root, product, actor, id, task_id, .tool_partial, lease, {
		'requestId': json2.Any(request)
		'model':     p.model
		'id':        p.id
		'name':      p.name
		'arguments': p.arguments
		'frames':    p.frames
	}, false, 0)!
}

fn checked_prefix(task map[string]json2.Any, data map[string]json2.Any) !ToolPrefix {
	limit := model.tool_call_limit(task, 4)!
	history := read_history(task, limit)!
	prior := field(task, 'toolIntent').as_map()
	finished := 'toolOutputDigest' in task
	request := if finished { str_field(prior, 'requestId') } else { str_field(task, 'toolRequestId') }
	validate_id(request)!
	name := str_field(data, 'name')
	id := str_field(data, 'id')
	selected := str_field(data, 'model')
	raw := str_field(data, 'arguments')
	frames := number(field(data, 'frames'))!
	if data.len != 6 || field(task, 'allowToolCalls') != json2.Any(true)
		|| str_field(task, 'status') != 'running' || str_field(data, 'requestId') != request
		|| !contracts.read_slot(limit, history.len + int(finished), 'toolIntent' in task && !finished)
		|| ('modelId' in task && str_field(task, 'modelId') != selected)
		|| (finished && str_field(prior, 'model') != selected)
		|| str_field(prior, 'id') == id || history.any(str_field(field(it.as_map(), 'intent').as_map(), 'id') == id)
		|| !contracts.argument_checkpoint(true, true, 0, frames, 0, raw.len) {
		return error(invalid_partial)
	}
	// Validate identity, size, UTF-8 and both raw and decoded credential markers.
	ToolPrefix{}.extend(id, name, selected, 0, raw, true)!
	args, _ := argument_snapshot(raw)!
	if !outcome_matches('noCredentials', json2.Any(json2.null), data)
		|| !outcome_matches('noCredentials', json2.Any(json2.null), args) {
		return error(invalid_partial)
	}
	return ToolPrefix{id, name, selected, raw, frames}
}

fn save_prefix(mut task map[string]json2.Any, data map[string]json2.Any) ! {
	next := checked_prefix(task, data)!
	if 'toolPartial' in task {
		last := checked_prefix(task, field(task, 'toolPartial').as_map())!
		if !contracts.argument_checkpoint(last.bound(next.id, next.name, next.model),
			next.arguments.starts_with(last.arguments), last.frames, next.frames,
			last.arguments.len, next.arguments.len) { return error(invalid_partial) }
	}
	task['toolPartial'] = data
}

// A final frame may overtake the timer. It must extend the persisted
// prefix as well as exactly match the host's complete in-memory stream.
fn finish_prefix(mut task map[string]json2.Any, result map[string]json2.Any) ! {
	if 'toolPartial' !in task { return }
	last := checked_prefix(task, field(task, 'toolPartial').as_map())!
	if !last.bound(str_field(result, 'id'), str_field(result, 'name'), str_field(result, 'model'))
		|| !str_field(result, 'arguments').starts_with(last.arguments) {
		return error(invalid_partial)
	}
	task.delete('toolPartial')
}

// Private companion of the interruption entry, committed in its transaction.
// Readers of the room, exports and model context never receive the block.
fn archive_prefix(prior map[string]json2.Any, revision int, interrupted bool, accepted bool,
	mut put map[string]json2.Any) ! {
	if !contracts.argument_archive('toolPartial' in prior, interrupted, accepted) { return }
	if revision >= 2147483647 { return error(invalid_partial) }
	data := field(prior, 'toolPartial').as_map()
	p := checked_prefix(prior, data)!
	args, _ := argument_snapshot(p.arguments)!
	block := {
		'type':      json2.Any('toolCall')
		'id':        p.id
		'name':      p.name
		'arguments': args
	}
	put['interrupted-' + (revision + 1).str()] = {
		'actor':      field(prior, 'actor')
		'taskId':     field(prior, 'id')
		'attempt':    field(prior, 'attempt')
		'model':      json2.Any(p.model)
		'stopReason': 'aborted'
		'content':    [json2.Any(block)]
		'prefix':     p.arguments
		'frames':     p.frames
	}
}

// Internal history only. Bind the immutable entry, task and submitter.
// A snapshot can never be replayed as a catalog intent.
pub fn interrupted_tool(root string, product string, actor string, id string, task_id string,
	revision int) !json2.Any {
	validate_scope(product)!
	validate_id(id)!
	validate_id(task_id)!
	if revision < 2 { return error(invalid_partial) }
	key := 'interrupted-' + revision.str()
	at := chord.select_at(root, product, id, revision, ['entry-' + revision.str(), key])!
	entry := committed_entry(at.docs, revision)!
	if str_field(entry, 'action') !in ['claim', 'fail', 'abort'] || str_field(entry, 'actor') != actor
		|| str_field(entry, 'taskId') != task_id || key !in at.docs { return error(invalid_partial) }
	before := chord.select_at(root, product, id, revision - 1, ['task-' + task_id])!
	prior := stored_task(before, task_id)!
	if str_field(prior, 'actor') != actor { return error(invalid_partial) }
	mut expected := map[string]json2.Any{}
	archive_prefix(prior, revision - 1, true, false, mut expected)!
	if key !in expected || model.digest(field(expected, key)) != model.digest(field(at.docs, key)) {
		return error(invalid_partial)
	}
	return field(expected, key)
}
