module durable

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

// The host supplies the authorized provider and both digests. Bind those
// values to the request ID and commit the user prompt in the same revision.
pub fn generate(root string, product string, actor string, args map[string]json2.Any) !json2.Any {
	return write(root, product, actor, args, 'generate')!
}

fn valid_model(value string) bool {
	return text_ok(value, 128, false) && value[0].is_alnum()
		&& value.bytes().all(it.is_alnum() || it in [`_`, `-`, `.`, `/`, `:`, `@`])
}

// Never persist an arbitrary provider envelope, tool calls or instructions.
// The leased worker can commit a single bounded, untrusted text response.
pub fn respond(root string, product string, actor string, id string, task_id string, lease string,
	result map[string]json2.Any) !json2.Any {
	if result.len != 4 || !text_ok(str_field(result, 'text'), 4096, true)
		|| !valid_model(str_field(result, 'model')) {
		return error('Invalid Vroom generation result')
	}
	input_tokens := number(field(result, 'inputTokens'))!
	output_tokens := number(field(result, 'outputTokens'))!
	if !contracts.durable_usage(input_tokens, output_tokens) {
		return error('Invalid Vroom generation usage')
	}
	return checkpoint(root, product, actor, id, task_id, .respond, lease, result, false, 0)!
}
