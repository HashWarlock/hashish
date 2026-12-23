module extensions

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, str_field }
import hashish.internal.schema { CatalogSchema }
import json2

const invalid_response = 'Invalid extension response'

// Keep worker diagnostics and unvalidated output out of CLI and MCP errors.
fn (worker Manifest) response(raw string) !json2.Any {
	if !utf8.validate_str(raw) {
		return error(invalid_response)
	}
	value := parse_json(raw) or { return error(invalid_response) }
	if value !is map[string]json2.Any { return error(invalid_response) }
	reply := value.as_map()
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
	return worker.execute(input, false)!
}

// A longer deadline is reserved for model inference after broker admission.
// Direct tool calls always retain the normal five-second bound.
pub fn (worker Manifest) generate(input map[string]json2.Any) !json2.Any {
	if !worker.model_interface() { return error('Invalid model worker') }
	return worker.execute(input, true)!
}

fn (worker Manifest) execute(input map[string]json2.Any, inference bool) !json2.Any {
	request := encode(json2.Any({
		'protocol': json2.Any(1)
		'kind':     worker.kind
		'name':     worker.name
		'input':    json2.Any(input)
	}))
	raw := exchange_bounded(worker.name, worker.digest, request, inference)!
	return worker.response(raw)!
}
