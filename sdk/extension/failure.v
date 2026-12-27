module extension

import json2

// Keep provider diagnostics out of the protocol. Only a model tool may
// serialize a typed failure. No part of the response body crosses the pipe.
struct ModelFailure {
	Error
	status           int
	interrupted      bool
	provider_limit   bool
	context_overflow bool
	retry_after_ms   int
	usage            ?FailureUsage
}

struct FailureUsage {
	model         string
	input_tokens  i64
	output_tokens i64
}

// Attach only final provider counters to an existing typed failure. This
// cannot upgrade an arbitrary diagnostic to a retry or replace a receipt.
pub fn model_failure_usage(cause IError, model string, input i64, output i64) IError {
	if cause is ModelFailure {
		if cause.usage == none && worker_usage_valid(input, output) && model_label(model) {
			return ModelFailure{
				...cause
				usage: FailureUsage{model, input, output}
			}
		}
	}
	return error('Invalid model failure usage')
}

fn (_ ModelFailure) msg() string {
	return 'Model request failed'
}

// model_http_error reports an observed HTTP error status without its body.
pub fn model_http_error(status int) IError {
	if status < 400 || status > 599 { return error('Invalid model error status') }
	return ModelFailure{status: status}
}

// model_interrupted reports a transport interruption, never a schema error.
pub fn model_interrupted() IError {
	return ModelFailure{interrupted: true}
}

fn model_name(name string) bool {
	return name.starts_with('ext.model-') && name.len > 10 && name.len <= 52
		&& name[10..].bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`_`, `-`])
}

// A decoded map hides duplicate members. Check the already parsed request
// before calling the provider so no ambiguous input can elicit a retry.
fn check_model_members(body string, exact_protocol bool) ! {
	mut scanner := json2.new_scanner(body)
	mut objects := []map[string]bool{}
	mut previous := json2.Token{}
	mut envelope_key := ''
	mut input_key := ''
	for {
		token := scanner.next()!
		match token.kind {
			.eof { break }
			.lcbr { objects << map[string]bool{} }
			.rcbr { objects.pop() }
			.colon {
				key := previous.literal()
				if key in objects.last() { return error('Ambiguous model request') }
				objects[objects.len - 1][key] = true
				// json2.Any decodes all numbers as floats. Check the wire
				// tokens for integer controls before rounding can occur.
				if objects.len == 1 { envelope_key = key }
				if objects.len == 2 { input_key = key }
				if exact_protocol && objects.len == 1 && key == 'protocol' {
					version := scanner.next()!
					if version.kind != .int || version.literal() != '1' {
						return error('Invalid model protocol')
					}
				} else if exact_protocol && objects.len == 3 && envelope_key in ['poll', 'cancel']
					&& input_key == 'handle' && key == 'expiresAt' {
					expiry := scanner.next()!
					if expiry.kind != .int || !expiry.lit.all(it.is_digit()) {
						return error('Invalid job expiry')
					}
				} else if exact_protocol && objects.len == 3 && envelope_key == 'input'
					&& input_key == 'context' {
					if key == 'includeSavedTools' { return error('Unexpected model tool approval') }
					if key == 'toolCallLimit' {
						limit := scanner.next()!
						if limit.kind != .int || limit.literal() !in ['2', '3', '4'] {
							return error('Invalid model tool call limit')
						}
					} else if key == 'initialToolCount' {
						count := scanner.next()!
						if count.kind != .int { return error('Expected an integer initial tool count') }
						initial_tool_count(count.literal())!
					}
				}
			}
			else {}
		}
		previous = token
	}
}

struct FailureReply {
	protocol int = 1
	name     string
	failure  map[string]json2.Any
}

fn failure_frame(name string, failure ModelFailure) !string {
	if !worker_failure_valid(failure.status, failure.interrupted, failure.provider_limit,
		failure.context_overflow) || !worker_hint_valid(failure.status, failure.interrupted,
		failure.provider_limit, failure.context_overflow, failure.retry_after_ms) {
		return error('Invalid model failure')
	}
	mut fields := map[string]json2.Any{}
	if failure.interrupted {
		fields['interrupted'] = true
	} else {
		fields['httpStatus'] = failure.status
		if failure.context_overflow { fields['contextOverflow'] = true }
		if failure.provider_limit { fields['providerLimit'] = true }
		if failure.retry_after_ms > 0 { fields['retryAfterMs'] = failure.retry_after_ms }
	}
	if usage := failure.usage {
		fields['usage'] = {
			'model':        json2.Any(usage.model)
			'inputTokens':  usage.input_tokens
			'outputTokens': usage.output_tokens
		}
	}
	return json2.encode(FailureReply{name: name, failure: fields})
}
