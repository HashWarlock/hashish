module durable

import hashish.internal.contracts
import hashish.internal.model { field, parse_json, str_field, valid_digest }
import hashish.internal.security { outcome_matches }
import json2
import rand

// These projections are built by the authorized host. No raw output is
// passed to the summary provider or supplied by a client.
pub struct ReadProjection {
pub:
	base   string
	hashes []string
}

fn retained_reads(turn map[string]json2.Any) bool {
	return contracts.retain_reads(field(turn, 'retainToolResults') == json2.Any(true),
		field(turn, 'includeTools') == json2.Any(true), field(turn, 'allowToolCalls') == json2.Any(true),
		'allowToolSearch' in turn || 'saveToolMatches' in turn,
		turn.keys().any(it in ['afterTaskId', 'queuedRevision', 'waitForRelease', 'retryPolicy', 'maxPolls']))
}

// A digest alone remains sufficient for legacy, recomputable read tasks.
// Opted-in tasks must commit both the output and the digest in one write.
pub fn retain_tool_result(root string, product string, actor string, id string, task_id string,
	lease string, hash string, request_id string, output string) !i64 {
	task := checkpoint(root, product, actor, id, task_id, .tool_result, lease, {
		'digest':    json2.Any(hash)
		'requestId': request_id
		'output':    output
	}, false, 0)!
	return field(task.as_map(), 'leaseUntil').i64()
}

fn check_retained(task map[string]json2.Any, limit int, prior int, review bool) ! {
	if 'retainToolResults' !in task {
		if 'toolOutputs' in task || review { return error('Unapproved saved result') }
		return
	}
	if !retained_reads(task) { return error('Invalid result retention') }
	mut outputs := []json2.Any{}
	if 'toolOutputs' in task {
		raw := field(task, 'toolOutputs')
		if raw !is []json2.Any || raw.as_array().len !in 1 .. 5 { return error('Invalid saved outputs') }
		outputs = raw.as_array().clone()
	}
	if !contracts.retained_prefix(limit, prior, 'toolIntent' in task, 'toolOutputDigest' in task,
		outputs.len, review) {
		return error('Incomplete saved pair')
	}
	for output in outputs {
		if output !is string || output.len !in 1 .. 16385 { return error('Invalid saved output') }
		value := parse_json(output) or { return error('Invalid saved output') }
		if (value !is map[string]json2.Any && value !is []json2.Any)
			|| !outcome_matches('noCredentials', json2.Any(json2.null), value) {
			return error('Invalid saved catalog data')
		}
	}
}

// Bind each approved original call to the smaller packet. Keep its model
// call ID and arguments, but mint a new provider key for the changed body.
// A crash after publication will see the same key and all of the pairs.
fn bind_recovered_reads(mut task map[string]json2.Any, hashes []string) ! {
	limit := model.tool_call_limit(task, 4)!
	history := read_history(task, limit)!
	check_retained(task, limit, history.len, true)!
	if hashes.len != history.len + 1 || hashes.any(!valid_digest(it))
		|| hashes.last() == str_field(task, 'toolOutputDigest') {
		return error('Invalid recovered read projection')
	}
	mut earlier := []json2.Any{}
	for i, item in history {
		earlier << json2.Any({'intent':field(item.as_map(), 'intent'), 'digest':hashes[i]})
	}
	if earlier.len > 0 { task['toolHistory'] = earlier }
	mut intent := field(task, 'toolIntent').as_map().clone()
	intent['requestId'] = rand.uuid_v4()
	task['toolIntent'] = intent
	task['toolOutputDigest'] = hashes.last()
	check_tool_state(task)!
}

fn (hooks AutoSummary) projection(room map[string]json2.Any, files []json2.Any,
	task map[string]json2.Any, original bool) !ReadProjection {
	if 'retainToolResults' !in task { return ReadProjection{base: hooks.packet(room, files)!} }
	projection := hooks.reads(room, task)!
	history := read_history(task, model.tool_call_limit(task, 4)!)!
	if !valid_digest(projection.base) || projection.hashes.len != history.len + 1 {
		return error('Missing recovered reads')
	}
	if original {
		for i, item in history {
			if projection.hashes[i] != str_field(item.as_map(), 'digest') { return error('Catalog history changed') }
		}
		if projection.hashes.last() != str_field(task, 'toolOutputDigest') { return error('Catalog output changed') }
	}
	return projection
}

// A resumed lease may have advanced to a fresh proposal. Every original
// pair must still be at its old index, even if it is now in toolHistory.
// Only the host request key of the first changed request is replaced.
fn check_resumed_reads(submitted map[string]json2.Any, task map[string]json2.Any) ! {
	if 'retainToolResults' !in submitted && 'retainToolResults' !in task { return }
	if !retained_reads(submitted) || !retained_reads(task)
		|| field(submitted, 'toolRequestId') != field(task, 'toolRequestId')
		|| field(submitted, 'toolCallLimit') != field(task, 'toolCallLimit')
		|| 'toolOutputs' !in task || 'toolIntent' !in task {
		return error('Recovery tool selection changed')
	}
	limit := model.tool_call_limit(task, 4)!
	before := read_history(submitted, limit)!
	after := read_history(task, limit)!
	outputs := field(task, 'toolOutputs').as_array()
	original := field(submitted, 'toolOutputs').as_array()
	if original.len != before.len + 1 || outputs.len < original.len || after.len < before.len {
		return error('Missing recovered pair')
	}
	for i, value in original {
		was := if i == before.len { field(submitted, 'toolIntent') } else { field(before[i].as_map(), 'intent') }
		now := if i == after.len { field(task, 'toolIntent') } else { field(after[i].as_map(), 'intent') }
		mut expected := was.as_map().clone()
		if i == before.len {
			key := str_field(now.as_map(), 'requestId')
			validate_id(key)!
			if key == str_field(expected, 'requestId') { return error('Expected a fresh provider request') }
			expected['requestId'] = key
		}
		if value != outputs[i] || expected != now.as_map() { return error('Recovered pair changed') }
	}
}
