module extensions

import hashish.internal.contracts
import hashish.internal.model { field, plan_id, registry_entries, sorted_keys, str_field, strings_any, valid_digest, valid_model_id }
import hashish.internal.schema
import json2

// Only reviewed registry data enters this descriptor. A worker is addressed
// by capability name, never by a path, command, URL or caller-supplied option.
pub struct Manifest {
pub:
	name            string
	kind            string
	input           map[string]json2.Any
	output          map[string]json2.Any
	digest          string
	retry           map[string]json2.Any
	context_window  int
	max_polls       int
	cancel_deferred bool
	model_ids       []string
}

fn approved_model_ids(value json2.Any) ![]string {
	if value !is []json2.Any || value.as_array().len !in 1 .. 33 {
		return error('Expected 1 to 32 approved model IDs')
	}
	mut ids := []string{}
	for item in value.as_array() {
		if item !is string || !valid_model_id(item.str()) || item.str() in ids {
			return error('Invalid or duplicate model ID')
		}
		ids << item.str()
	}
	return ids
}

// The empty selector belongs only to the legacy three-field interface.
pub fn (worker Manifest) allows_model(id string) bool {
	return contracts.model_grant(worker.model_ids.len, id != '', id in worker.model_ids && valid_model_id(id))
}

// The harness schema validates the protocol number, types and closed shape.
// Review must stay offline and cannot invoke or probe the declared programs.
pub fn registry(policy map[string]json2.Any, tools []string, chains []string) !map[string]Manifest {
	mut workers := map[string]Manifest{}
	for name, entry in registry_entries(policy, 'extensions') {
		data := entry.as_map()
		input := field(data, 'input').as_map()
		output := field(data, 'output').as_map()
		kind := str_field(data, 'kind')
		digest := str_field(data, 'digest')
		if !contracts.extension_registration('extension-v1' in chains, name in tools,
			name.starts_with('ext.') && plan_id(name[4..]), valid_digest(digest), kind,
			input.len, output.len, str_field(output, 'records') == 'array') {
			return error('Invalid or unapproved extension: ' + name)
		}
		retry := if 'retry' in data { field(data, 'retry').as_map() } else { map[string]json2.Any{} }
		mut window := 0
		if value := data['contextWindow'] {
			tokens, outside := schema.schema_integer(value)
			if outside != 0 || tokens < 1 || tokens > 10000000 {
				return error('Invalid model context window')
			}
			window = int(tokens)
		}
		mut polls := 0
		if value := data['maxPolls'] {
			limit, outside := schema.schema_integer(value)
			if outside != 0 || limit < 1 || limit > 256 || 'retry' !in data {
				return error('Model polling requires a bounded limit and a retry policy')
			}
			polls = int(limit)
		}
		mut cancel_deferred := false
		if value := data['cancelDeferred'] {
			if value !is bool || polls == 0 {
				return error('Deferred cancellation requires a boolean and an approved poll limit')
			}
			cancel_deferred = value.bool()
		}
		ids := if value := data['modelIds'] { approved_model_ids(value)! } else { []string{} }
		worker := Manifest{name, kind, input, output, digest, retry, window, polls, cancel_deferred, ids}
		// A malformed model declaration must not fall back to ordinary tool
		// execution, which would skip model-specific credential checks.
		if (name.starts_with('ext.model-') || window != 0 || ids.len > 0) && !worker.model_interface() {
			return error('Expected an approved model interface: ' + name)
		}
		if 'retry' in data {
			if !worker.model_interface() { return error('Only a model worker can declare retries') }
			schema.retry_policy(field(data, 'retry'))!
		}
		workers[name] = worker
	}
	return workers
}

// Every deferred response and poll must use the reviewed model shape and
// an explicit retry policy, even if that policy disables retries.
fn (worker Manifest) can_poll() bool {
	if worker.max_polls < 1 || worker.max_polls > 256 || !worker.model_interface() {
		return false
	}
	schema.retry_policy(worker.retry) or { return false }
	return true
}

// The caller sees only declared fields. Product identity for a connector
// and scoped metrics for an exporter come exclusively from the engine.
pub fn fields_schema(fields map[string]json2.Any) map[string]json2.Any {
	mut properties := map[string]json2.Any{}
	for key, kind in fields {
		mut spec := {
			'type': kind
		}
		if kind.str() == 'integer' {
			spec['minimum'] = i64(-9007199254740991)
			spec['maximum'] = i64(9007199254740991)
		}
		properties[key] = json2.Any(spec)
	}
	return {
		'type':                 json2.Any('object')
		'properties':           json2.Any(properties)
		'required':             json2.Any(strings_any(sorted_keys(properties.keys())))
		'additionalProperties': json2.Any(false)
	}
}

// A model worker explicitly opts into this data boundary through its name
// and closed field signatures. No other tool can receive a Vroom packet.
pub fn (worker Manifest) model_interface() bool {
	return worker.name.starts_with('ext.model-') && worker.name.len > 'ext.model-'.len
		&& worker.kind == 'tool'
		&& ((worker.model_ids.len == 0 && worker.input.len == 3)
		|| (worker.model_ids.len in 1 .. 33 && worker.input.len == 4
		&& str_field(worker.input, 'modelId') == 'string'))
		&& (worker.output.len == 4
		|| (worker.output.len == 5 && str_field(worker.output, 'stopReason') == 'string'))
		&& str_field(worker.input, 'requestId') == 'string'
		&& str_field(worker.input, 'prompt') == 'string'
		&& str_field(worker.input, 'context') == 'object'
		&& str_field(worker.output, 'text') == 'string'
		&& str_field(worker.output, 'model') == 'string'
		&& str_field(worker.output, 'inputTokens') == 'integer'
		&& str_field(worker.output, 'outputTokens') == 'integer'
}
