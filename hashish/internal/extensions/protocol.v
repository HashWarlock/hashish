module extensions

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { ModelFailure, encode, field, json_member_count, parse_json, str_field }
import hashish.internal.schema { CatalogSchema }
import json2

const invalid_response = 'Invalid extension response'

// Check both raw and decoded member counts. Duplicate keys, even escaped
// ones, must never turn a limit into a transient HTTP failure.
fn model_failure(raw string, name string, reply map[string]json2.Any) IError {
	failure := field(reply, 'failure')
	if !contracts.extension_reply(reply.len,
		encode(field(reply, 'protocol')) == '1', str_field(reply, 'name') == name,
		failure is map[string]json2.Any) {
		return error(invalid_response)
	}
	detail := failure.as_map()
	if detail.len !in [1, 2] || json_member_count(raw, true) != 3 + detail.len {
		return error(invalid_response)
	}
	if detail.len == 1 && field(detail, 'interrupted') == json2.Any(true) {
		return ModelFailure{interrupted: true}
	}
	status := field(detail, 'httpStatus')
	code, invalid := schema.schema_integer(status)
	if invalid != 0 || code < 400 || code > 599 { return error(invalid_response) }
	limited := detail.len == 2
	if limited && (field(detail, 'providerLimit') != json2.Any(true)
		|| !contracts.retry_http(int(code), false)) {
		return error(invalid_response)
	}
	return ModelFailure{http_status: int(code), provider_limit: limited}
}

// Keep worker diagnostics and unvalidated output out of CLI and MCP errors.
fn (worker Manifest) response(raw string) !json2.Any {
	if !utf8.validate_str(raw) {
		return error(invalid_response)
	}
	value := parse_json(raw) or { return error(invalid_response) }
	if value !is map[string]json2.Any { return error(invalid_response) }
	reply := value.as_map()
	if worker.model_interface() {
		if 'failure' in reply { return model_failure(raw, worker.name, reply) }
		if json_member_count(raw, false) != 7 { return error(invalid_response) }
	}
	output := field(reply, 'output')
	if !contracts.extension_reply(reply.len, encode(field(reply, 'protocol')) == '1',
		str_field(reply, 'name') == worker.name, output is map[string]json2.Any) {
		return error(invalid_response)
	}
	spec := CatalogSchema{ root: json2.Any(fields_schema(worker.output)) }
	spec.validate(output.as_map(), 'output') or { return error(invalid_response) }
	return output
}

pub fn (worker Manifest) invoke(input map[string]json2.Any) !json2.Any {
	return worker.execute(input, false, ignore_preview, ignore_delta)!
}

// A longer deadline is reserved for model inference after broker admission.
// Direct tool calls always retain the normal five-second bound.
pub fn (worker Manifest) generate(input map[string]json2.Any, publish PublishPreview, first_delta ObserveDelta) !json2.Any {
	if !worker.model_interface() { return error('Invalid model worker') }
	return worker.execute(input, true, publish, first_delta)!
}

fn (worker Manifest) execute(input map[string]json2.Any, inference bool, publish PublishPreview, first_delta ObserveDelta) !json2.Any {
	request := encode(json2.Any({
		'protocol': json2.Any(1)
		'kind':     worker.kind
		'name':     worker.name
		'input':    json2.Any(input)
	}))
	mut stream := ModelStream{
		name: if worker.model_interface() { worker.name } else { '' }
		publish: publish
		first_delta: first_delta
	}
	raw := exchange_bounded(worker.name, worker.digest, request, inference, mut stream)!
	return worker.finish_response(raw, stream)!
}

fn (worker Manifest) finish_response(raw string, stream ModelStream) !json2.Any {
	if stream.fragment.len > 0 { return error(invalid_response) }
	output := worker.response(raw) or {
		// A provider status precedes the body. Once a delta is accepted
		// only interruption can describe an unfinished response.
		if err is ModelFailure && stream.count > 0 && !err.interrupted {
			return error(invalid_response)
		}
		return err
	}
	stream.check_final(output.as_map())!
	return output
}
