module durable

import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_model_id }
import json2

// The host supplies the authorized provider and both digests. Bind those
// values to the request ID. Held turns publish the prompt at activation.
pub fn generate(root string, product string, actor string, args map[string]json2.Any) !json2.Any {
	return generate_checked(root, product, actor, args, fn () ! {})!
}

// Recheck current file permissions before recording a generation or
// returning an existing receipt, including a duplicate won by a peer.
pub fn generate_checked(root string, product string, actor string, args map[string]json2.Any,
	guard fn () !) !json2.Any {
	return write_attempt(root, product, actor, args, 'generate', 0, guard)!
}

fn valid_model(value string) bool {
	return valid_model_id(value) && text_ok(value, 128, false)
}

// A preview belongs to one attempt. It has no message ordinal, request
// capability, usage record, or place in a later context window.
pub fn preview(root string, product string, actor string, id string, task_id string, lease string,
	model_name string, text string) ! {
	if !valid_model(model_name) || !text_ok(text, 4096, true) {
		return error('Invalid Vroom generation preview')
	}
	checkpoint(root, product, actor, id, task_id, .preview, lease, {
		'model': json2.Any(model_name)
		'text': json2.Any(text)
	}, false, 0)!
}

fn progress_matches(task map[string]json2.Any, result map[string]json2.Any, final_reply bool) bool {
	if 'allowToolCalls' in task && !final_reply { return false }
	if 'toolIntent' in task && ('toolOutputDigest' !in task
		|| str_field(field(task, 'toolIntent').as_map(), 'model') != str_field(result, 'model')) {
		return false
	}
	// Apply the submitted choice even before the first preview, including
	// a length stop with no text. Legacy tasks let the worker choose.
	if 'modelId' in task && str_field(task, 'modelId') != str_field(result, 'model') { return false }
	last := field(task, 'preview').as_map()
	before := str_field(last, 'text')
	text := str_field(result, 'text')
	same := 'preview' !in task || str_field(last, 'model') == str_field(result, 'model')
	// A zero-output length stop settles without a message. It cannot
	// replace or discard a provisional prefix that was already released.
	if final_reply && text == '' {
		return str_field(task, 'kind') == 'generation' && 'preview' !in task
			&& str_field(result, 'stopReason') == 'length' && field(result, 'outputTokens').i64() == 0
	}
	return contracts.durable_progress(str_field(task, 'kind') == 'generation', same,
		text.starts_with(before), before.len, text.len, final_reply)
}

// Never persist an arbitrary provider envelope or a tool call as an answer.
// The leased worker can commit a single bounded, untrusted text response.
pub fn respond(root string, product string, actor string, id string, task_id string, lease string,
	result map[string]json2.Any) !json2.Any {
	return respond_in_window(root, product, actor, id, task_id, lease, result, 0)!
}

// Only the reviewed worker manifest supplies these facts. Zero disables
// the corresponding advisory. Neither setting is a worker response field.
@[params]
pub struct CompletionLimits {
pub:
	max_output_tokens int
	hooks GenerationHooks
}

// The caller has rechecked the reviewed policy and the original context.
// A usage signal annotates the answer. It never reopens the lease or spends
// another attempt. Keep plain four-field receipts unchanged by default.
pub fn respond_in_window(root string, product string, actor string, id string, task_id string,
	lease string, result map[string]json2.Any, window int, limits CompletionLimits) !json2.Any {
	accepted := completion_result(result, window, limits)!
	return checkpoint(root, product, actor, id, task_id, .respond, lease, accepted, false, 0, limits.hooks)!
}

fn completion_result(result map[string]json2.Any, window int, limits CompletionLimits) !map[string]json2.Any {
	extended := 'stopReason' in result
	if result.len != 4 + int(extended) || field(result, 'text') !is string
		|| !valid_model(str_field(result, 'model')) || window < 0 || window > 10000000
		|| (limits.max_output_tokens != 0 && !contracts.completion_budget(limits.max_output_tokens, extended)) {
		return error('Invalid Vroom generation result')
	}
	input_tokens := number(field(result, 'inputTokens'))!
	output_tokens := number(field(result, 'outputTokens'))!
	if !contracts.durable_usage(input_tokens, output_tokens) {
		return error('Invalid Vroom generation usage')
	}
	reason := if extended { str_field(result, 'stopReason') } else { 'stop' }
	text := str_field(result, 'text')
	if !contracts.completion_text(reason, text.len, output_tokens, text_ok(text, 4096, true)) {
		return error('Invalid Vroom generation completion')
	}
	mut accepted := result.clone()
	if contracts.completion_overflow(reason, input_tokens, output_tokens, window) {
		accepted['contextOverflow'] = true
	}
	if contracts.completion_short(reason, output_tokens, limits.max_output_tokens) {
		accepted['recoverableLength'] = true
	}
	return accepted
}
