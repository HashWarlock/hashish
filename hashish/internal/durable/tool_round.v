module durable

import hashish.internal.contracts
import hashish.internal.model { field, read_arguments, str_field, valid_digest }
import hashish.internal.security { outcome_matches }
import json2
import rand

// The provider's ID only correlates its two messages. Both upstream
// idempotency keys are host-generated and survive lease replacement.
pub fn tool_intent(root string, product string, actor string, id string, task_id string, lease string,
	call map[string]json2.Any) !json2.Any {
	return checkpoint(root, product, actor, id, task_id, .tool_intent, lease, call, false, 0)!
}

pub fn tool_result(root string, product string, actor string, id string, task_id string, lease string,
	hash string) ! {
	checkpoint(root, product, actor, id, task_id, .tool_result, lease, {
		'digest': json2.Any(hash)
	}, false, 0)!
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

fn check_tool_state(task map[string]json2.Any) ! {
	active := 'toolRequestId' in task
	saved := 'toolIntent' in task
	finished := 'toolOutputDigest' in task
	if 'allowToolCalls' !in task {
		if active || saved || finished { return error('Unapproved catalog read') }
		return
	}
	if field(task, 'allowToolCalls') != json2.Any(true) || field(task, 'includeTools') != json2.Any(true)
		|| str_field(task, 'kind') != 'generation' || 'preview' in task || 'retryPolicy' in task
		|| 'maxPolls' in task || active != (str_field(task, 'status') in ['pending', 'running']
		&& number(field(task, 'attempt'))! > 0) || (saved && !active) || (finished && !saved) {
		return error('Invalid catalog read state')
	}
	if active { validate_id(str_field(task, 'toolRequestId'))! }
	if !saved { return }
	intent := field(task, 'toolIntent').as_map()
	validate_id(str_field(intent, 'requestId'))!
	if intent.len != 8 || str_field(intent, 'replay') != 'safe'
		|| str_field(intent, 'requestId') == str_field(task, 'toolRequestId')
		|| (finished && !valid_digest(str_field(task, 'toolOutputDigest'))) {
		return error('Invalid catalog read checkpoint')
	}
	check_proposal(task, intent)!
}

// Called only after the task owner, running status, lease and expiry match.
// A recovered read is recomputed and compared, never charged or stored twice.
fn save_tool_progress(mut task map[string]json2.Any, operation Operation, result map[string]json2.Any,
	now i64) ! {
	if 'allowToolCalls' !in task || 'toolRequestId' !in task || 'toolOutputDigest' in task {
		return error('Catalog read unavailable')
	}
	if operation == .tool_intent {
		if result.len != 6 || 'toolIntent' in task { return error('Unexpected catalog read') }
		check_proposal(task, result)!
		mut intent := result.clone()
		intent['requestId'] = rand.uuid_v4()
		intent['replay'] = 'safe'
		task['toolIntent'] = intent
	} else {
		hash := str_field(result, 'digest')
		if 'toolIntent' !in task || !valid_digest(hash) {
			return error('Unexpected catalog result')
		}
		task['toolOutputDigest'] = hash
		task['leaseUntil'] = now + contracts.durable_lease(true)
	}
}

fn clear_tool_progress(mut task map[string]json2.Any) {
	task.delete('toolRequestId')
	task.delete('toolIntent')
	task.delete('toolOutputDigest')
}
