module extensions

import hashish.internal.contracts
import hashish.internal.model { field, plan_id, registry_entries, sorted_keys, str_field, strings_any, valid_digest }
import json2

// Only reviewed registry data enters this descriptor. A worker is addressed
// by capability name, never by a path, command, URL or caller-supplied option.
pub struct Manifest {
pub:
	name   string
	kind   string
	input  map[string]json2.Any
	output map[string]json2.Any
	digest string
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
		workers[name] = Manifest{name, kind, input, output, digest}
	}
	return workers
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
