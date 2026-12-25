module workflow

import hashish.internal.contracts
import hashish.internal.model { field, render, sorted_keys, str_field, strings_any }
import hashish.internal.schema { schema_type }
import hashish.internal.security { outcome_integer, outcome_matches }
import json2

// Graphs are compiled only from the approved registry. A request supplies
// input values, never edges, agents, executable code or exit conditions.
pub fn workflow_input_schema(node map[string]json2.Any) map[string]json2.Any {
	mut properties := map[string]json2.Any{}
	for key, kind in field(node, 'fields').as_map() {
		properties[key] = json2.Any({
			'type': kind
		})
	}
	return {
		'type':                 json2.Any('object')
		'properties':           json2.Any(properties)
		'required':             json2.Any(strings_any(sorted_keys(properties.keys())))
		'additionalProperties': json2.Any(false)
	}
}

pub fn workflow_value(results map[string]json2.Any, path string) !json2.Any {
	mut current := json2.Any(results)
	for segment in path.split('.') {
		parent := current
		if parent is map[string]json2.Any {
			current = parent.as_map()[segment] or { return error('Missing value for ' + path) }
		} else if parent is []json2.Any && segment.bytes().all(it.is_digit()) {
			current = parent.as_array()[segment.int()] or { return error('Missing item for ' + path) }
		} else {
			return error('Cannot resolve ' + path)
		}
	}
	return current
}

fn exit_operand_matches(value json2.Any, kind string) bool {
	return if kind == 'integer' { outcome_integer(value) } else { schema_type(value, kind) }
}

fn workflow_passes(criterion map[string]json2.Any, value json2.Any) bool {
	op := str_field(criterion, 'op')
	kind := match value {
		string { 'string' }
		[]json2.Any { 'array' }
		map[string]json2.Any { 'object' }
		bool { 'boolean' }
		else {
			if !outcome_integer(value) { return false }
			'integer'
		}
	}
	expected := field(criterion, 'value')
	if !contracts.exit_criterion_valid(op, kind, criterion.len, 'value' in criterion,
		exit_operand_matches(expected, kind)) { return false }
	if op == 'nonempty' { return outcome_matches(op, expected, value) }
	if kind == 'integer' { return contracts.exit_integer_passes(op, value.i64(), expected.i64()) }
	return render(value, .canonical) == render(expected, .canonical)
}

pub fn workflow_exit(criteria json2.Any, output json2.Any) !bool {
	if criteria !is []json2.Any || output !is map[string]json2.Any {
		return error('Invalid exit criteria or output')
	}
	fields := output.as_map()
	checks := criteria.as_array()
	mut approved := 0
	for i, test in checks {
		if test !is map[string]json2.Any { return error('Invalid exit criterion') }
		key := str_field(test.as_map(), 'field')
		passed := key != '' && key in fields && workflow_passes(test.as_map(), field(fields, key))
		next, complete := contracts.checks_advance(checks.len, approved, i, passed)
		if next < 0 { return error('Exit criterion failed for ' + key) }
		if complete { return true }
		approved = next
	}
	return error('Workflow requires exit criteria')
}

// Pick by completed worker identity, never by whether its value looks usable.
pub fn output_value(results map[string]json2.Any, spec map[string]json2.Any) !json2.Any {
	if 'paths' !in spec { return workflow_value(results, str_field(spec, 'path'))! }
	mut selected := ''
	for path in field(spec, 'paths').as_array() {
		if path.str().all_before('.') !in results { continue }
		if selected != '' { return error('Multiple completed branches for output') }
		selected = path.str()
	}
	if selected == '' { return error('Missing completed branch for output') }
	return workflow_value(results, selected)!
}
