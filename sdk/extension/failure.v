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
	mut fields := map[string]json2.Any{}
	if failure.interrupted && failure.status == 0 && !failure.provider_limit && !failure.context_overflow {
		fields['interrupted'] = true
	} else if !failure.interrupted && failure.status >= 400 && failure.status <= 599 {
		fields['httpStatus'] = failure.status
		if failure.context_overflow {
			if failure.provider_limit || !model_limit_candidate(failure.status) {
				return error('Invalid context overflow')
			}
			fields['contextOverflow'] = true
		} else if failure.provider_limit {
			if !retry_status(failure.status) { return error('Invalid provider limit') }
			fields['providerLimit'] = true
		}
	} else {
		return error('Invalid model failure')
	}
	return json2.encode(FailureReply{name: name, failure: fields})
}
