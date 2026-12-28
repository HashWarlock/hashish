module durable

import hashish.internal.contracts
import hashish.internal.model { field, read_arguments, str_field, valid_digest }
import hashish.internal.security { outcome_matches }
import json2
import rand

// Provider IDs correlate assistant and tool messages. Each upstream
// idempotency key is host-generated and survives lease replacement.
pub fn tool_intent(root string, product string, actor string, id string, task_id string, lease string,
	call map[string]json2.Any) !json2.Any {
	if call.len != 6 || 'previousDigest' in call { return error('Invalid catalog proposal') }
	return checkpoint(root, product, actor, id, task_id, .tool_intent, lease, call, false, 0)!
}

// A late delivery under the same lease cannot advance a different round.
pub fn next_tool_intent(root string, product string, actor string, id string, task_id string, lease string,
	call map[string]json2.Any, previous_digest string) !json2.Any {
	if call.len != 6 || 'previousDigest' in call || !valid_digest(previous_digest) {
		return error('Invalid catalog continuation')
	}
	mut next := call.clone()
	next['previousDigest'] = previous_digest
	return checkpoint(root, product, actor, id, task_id, .tool_intent, lease, next, false, 0)!
}

pub fn tool_result(root string, product string, actor string, id string, task_id string, lease string,
	hash string) !i64 {
	task := checkpoint(root, product, actor, id, task_id, .tool_result, lease, {
		'digest': json2.Any(hash)
	}, false, 0)!
	return field(task.as_map(), 'leaseUntil').i64()
}

pub fn next_tool_result(root string, product string, actor string, id string, task_id string, lease string,
	hash string, request_id string) !i64 {
	task := checkpoint(root, product, actor, id, task_id, .tool_result, lease, {
		'digest':    json2.Any(hash)
		'requestId': request_id
	}, false, 0)!
	return field(task.as_map(), 'leaseUntil').i64()
}

fn check_proposal(task map[string]json2.Any, call map[string]json2.Any) ! {
	args := read_arguments(call)!
	name := str_field(call, 'model')
	if !valid_model(name) || ('modelId' in task && name != str_field(task, 'modelId'))
		|| !contracts.durable_usage(number(field(call, 'inputTokens'))!, number(field(call, 'outputTokens'))!)
		|| !outcome_matches('noCredentials', json2.Any(json2.null), call)
		|| !outcome_matches('noCredentials', json2.Any(json2.null), args) {
		return error('Invalid model read proposal')
	}
}

fn read_history(task map[string]json2.Any, limit int) ![]json2.Any {
	if 'toolHistory' !in task { return []json2.Any{} }
	value := field(task, 'toolHistory')
	if value !is []json2.Any || value.as_array().len < 1 || value.as_array().len >= limit {
		return error('Invalid catalog read history')
	}
	return value.as_array().clone()
}

fn check_tool_state(task map[string]json2.Any) ! {
	discovery := model.discovery_requested(task)!
	active := 'toolRequestId' in task
	saved := 'toolIntent' in task
	finished := 'toolOutputDigest' in task
	if 'allowToolCalls' !in task {
		if active || saved || finished || 'toolHistory' in task || 'toolCallLimit' in task
			|| 'retainToolResults' in task || 'toolOutputs' in task {
			return error('Unapproved catalog read')
		}
		return
	}
	limit := model.tool_call_limit(task, 4)!
	mut history := read_history(task, limit)!
	review := 'overflowReview' in task
	if review && (field(task, 'overflowReview') != json2.Any(true)
		|| str_field(task, 'status') != 'failed' || str_field(task, 'reason') != 'context_overflow'
		|| 'resumeRequestId' in task) { return error('Invalid saved overflow state') }
	check_retained(task, limit, history.len, review)!
	if field(task, 'allowToolCalls') != json2.Any(true) || field(task, 'includeTools') != json2.Any(true)
		|| str_field(task, 'kind') != 'generation' || 'preview' in task || 'retryPolicy' in task
		|| 'maxPolls' in task || active != ((review || str_field(task, 'status') in ['pending', 'running'])
		&& number(field(task, 'attempt'))! > 0) || (saved && !active)
		|| ((finished || history.len > 0) && !saved) {
		return error('Invalid catalog read state')
	}
	if active { validate_id(str_field(task, 'toolRequestId'))! }
	if !saved { return }
	// Validate the recorded prefix and the current proposal as one sequence.
	history << json2.Any({
		'intent': field(task, 'toolIntent')
		'digest': field(task, 'toolOutputDigest')
	})
	mut requests := [str_field(task, 'toolRequestId')]
	mut ids := []string{}
	selected := str_field(field(task, 'toolIntent').as_map(), 'model')
	for index, value in history {
		item := value.as_map()
		intent := field(item, 'intent').as_map()
		key := str_field(intent, 'requestId')
		call_id := str_field(intent, 'id')
		validate_id(key)!
		if value !is map[string]json2.Any || item.len != 2 || field(item, 'intent') !is map[string]json2.Any
			|| intent.len != 8 || str_field(intent, 'replay') != 'safe'
			|| str_field(intent, 'model') != selected || key in requests || call_id in ids
			|| ((index + 1 < history.len || finished) && !valid_digest(str_field(item, 'digest'))) {
			return error('Invalid catalog read checkpoint')
		}
		check_proposal(task, intent)!
		if discovery {
			// An approved saved prefix can precede the first search. The
			// engine reconstructs its exact names from the frozen input.
			if index == 0 && 'includeSavedTools' !in task && str_field(intent, 'name') != 'tool_search' {
				return error('Expected tool discovery first')
			}
			if str_field(intent, 'name') == 'tool_search' {
				model.discovery_arguments(read_arguments(intent)!)!
			}
		}
		requests << key
		ids << call_id
	}
}

// Called only after the task owner, running status, lease and expiry match.
// The usage update and intent are committed in the same transaction.
fn save_tool_progress(mut task map[string]json2.Any, operation Operation, result map[string]json2.Any,
	now i64) ! {
	if 'allowToolCalls' !in task || 'toolRequestId' !in task {
		return error('Catalog read unavailable')
	}
	limit := model.tool_call_limit(task, 4)!
	if operation == .tool_intent {
		mut history := read_history(task, limit)!
		finished := 'toolOutputDigest' in task
		completed := history.len + int(finished)
		if !contracts.read_slot(limit, completed, 'toolIntent' in task && !finished)
			|| finished != ('previousDigest' in result)
			|| (finished && str_field(task, 'toolOutputDigest') != str_field(result, 'previousDigest')) {
			return error('Unexpected catalog read')
		}
		mut intent := map[string]json2.Any{}
		for key, value in result {
			if key != 'previousDigest' { intent[key] = value }
		}
		if intent.len != 6 { return error('Invalid catalog proposal') }
		if finished {
			history << json2.Any({
				'intent': field(task, 'toolIntent')
				'digest': field(task, 'toolOutputDigest')
			})
			task['toolHistory'] = history
			task.delete('toolOutputDigest')
		}
		intent['requestId'] = rand.uuid_v4()
		intent['replay'] = 'safe'
		task['toolIntent'] = intent
		check_tool_state(task)!
	} else {
		hash := str_field(result, 'digest')
		retain := 'retainToolResults' in task
		if retain != ('output' in result) || 'toolIntent' !in task || 'toolOutputDigest' in task || !valid_digest(hash)
			|| (!retain && limit == 1 && 'requestId' in result)
			|| ((retain || limit > 1) && str_field(result, 'requestId') != str_field(field(task, 'toolIntent').as_map(), 'requestId')) {
			return error('Unexpected catalog result')
		}
		task['toolOutputDigest'] = hash
		if retain {
			mut outputs := if 'toolOutputs' in task { field(task, 'toolOutputs').as_array().clone() } else { []json2.Any{} }
			outputs << field(result, 'output')
			task['toolOutputs'] = outputs
			check_tool_state(task)!
		}
		task['leaseUntil'] = lease_deadline(now, true)!
	}
}

fn clear_tool_progress(mut task map[string]json2.Any) {
	task.delete('streamThinking')
	task.delete('toolPartial')
	task.delete('toolOutputs')
	task.delete('toolRequestId')
	task.delete('toolIntent')
	task.delete('toolHistory')
	task.delete('toolOutputDigest')
}
