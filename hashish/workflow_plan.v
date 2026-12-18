module hashish

import json2

const plan_types = ['string', 'integer', 'boolean', 'object', 'array']

fn plan_id(id string) bool {
	return id.len in 1 .. 49 && id[0] >= `a` && id[0] <= `z`
		&& id.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`_`, `-`])
}

fn plan_field(key string) bool {
	return key.len in 1 .. 65 && key[0].is_letter()
		&& key.bytes().all(it.is_alnum() || it in [`_`, `-`])
}

fn plan_object(value json2.Any, keys []string) !map[string]json2.Any {
	if value !is map[string]json2.Any || value.as_map().len != keys.len
		|| keys.any(it !in value.as_map()) {
		return error('Expected exactly these workflow properties: ' + keys.join(', '))
	}
	return value.as_map()
}

fn plan_fields(node map[string]json2.Any) !map[string]json2.Any {
	fields := field(node, 'fields')
	if fields !is map[string]json2.Any || fields.as_map().len == 0
		|| fields.as_map().keys().any(!plan_field(it)) {
		return error('Workflow fields must be a nonempty object with valid names')
	}
	return fields.as_map()
}

// Paths can only read upstream results. Check known input types at review
// time and leave selectors into dynamic results to runtime validation.
fn plan_binding(path string, ancestors map[string]bool, input string, inputs map[string]json2.Any, wanted string) ! {
	if path == '' { return error('Missing workflow binding') }
	keys := path.split('.')
	if keys[0] !in ancestors {
		return error('Binding must reference an ancestor node')
	}
	for key in keys[1..] {
		if !plan_field(key) && !(key.len in 1 .. 10 && key.bytes().all(it.is_digit())
			&& key.int().str() == key) {
			return error('Invalid workflow selector')
		}
	}
	if keys[0] != input { return }
	kind := if keys.len == 1 { 'object' } else { str_field(inputs, keys[1]) }
	if kind == '' || (keys.len > 2 && kind !in ['object', 'array'])
		|| (keys.len <= 2 && kind != wanted) {
		return error('Unknown or incompatible workflow input binding')
	}
}

fn plan_skill(b Broker, node map[string]json2.Any, ancestors map[string]bool, input string, inputs map[string]json2.Any) ! {
	actor := str_field(node, 'agent')
	name := str_field(node, 'skill')
	if actor in [b.master, b.security_agent] || actor !in b.agents || name !in b.agents[actor] {
		return error('Workflow worker or grant unavailable')
	}
	skill := b.skills[name] or { return error('Unknown workflow skill') }
	if skill.steps.len == 0 || skill.steps.any(it in management_tools) {
		return error('Workflow skills must be read-only')
	}
	if str_field(node, 'kind') == 'context' && skill.steps != ['context.build'] {
		return error('Context node requires the context.build tool')
	}
	schema := skill.input_schema()
	args := field(node, 'args')
	if args !is map[string]json2.Any || string_list(schema, 'required').any(it !in args.as_map()) {
		return error('Missing workflow arguments')
	}
	properties := field(schema, 'properties').as_map()
	for key, _ in args.as_map() {
		prop := properties[key] or { return error('Unknown workflow argument') }
		plan_binding(str_field(args.as_map(), key), ancestors, input, inputs,
			str_field(prop.as_map(), 'type'))!
	}
}

fn plan_exit(node map[string]json2.Any, outputs map[string]json2.Any) ! {
	criteria := field(node, 'criteria')
	if criteria !is []json2.Any || criteria.as_array().len == 0 {
		return error('Workflow requires exit criteria')
	}
	for test in criteria.as_array() {
		op := str_field(test.as_map(), 'op')
		criterion := plan_object(test, if op == 'nonempty' {
			['field', 'op']
		} else {
			['field', 'op', 'value']
		})!
		key := str_field(criterion, 'field')
		spec := outputs[key] or { return error('Unknown exit field') }
		kind := str_field(spec.as_map(), 'type')
		valid := match op {
			'nonempty' { kind in ['string', 'array', 'object'] }
			'equals' { schema_type(field(criterion, 'value'), kind) }
			'atLeast' { kind == 'integer' && schema_type(field(criterion, 'value'), 'integer') }
			else { false }
		}
		if !valid { return error('Invalid exit criterion for ' + key) }
	}
}

// Compile a bounded DAG in deterministic dependency order. A source appearing
// earlier in the array conveys no authority. Each gate must be an ancestor.
fn workflow_plan(b Broker, name string, definition json2.Any) ![]map[string]json2.Any {
	spec := plan_object(definition, ['description', 'nodes'])!
	list := field(spec, 'nodes')
	if !plan_id(name) || catalog_blank(str_field(spec, 'description')) || list !is []json2.Any
		|| list.as_array().len !in 6 .. 33 {
		return error('Expected a named workflow with 6 to 32 nodes')
	}
	mut nodes := map[string]map[string]json2.Any{}
	mut gates := map[string]string{}
	mut workers := []string{}
	for value in list.as_array() {
		kind := str_field(value.as_map(), 'kind')
		extra := match kind {
			'input', 'output' { ['fields'] }
			'context', 'agent' { ['agent', 'skill', 'args'] }
			'security' { ['agent', 'minEvidence', 'requireClean'] }
			'exit' { ['criteria'] }
			else { return error('Unknown workflow node kind') }
		}
		mut keys := ['id', 'kind', 'needs', 'outcome']
		if !plan_id(str_field(value.as_map(), 'outcome')) {
			return error('Each workflow node must declare a valid outcome')
		}
		keys << extra
		node := plan_object(value, keys)!
		id := str_field(node, 'id')
		if !plan_id(id) || id in nodes || kind in gates {
			return error('Duplicate or invalid workflow node')
		}
		deps := field(node, 'needs')
		if deps !is []json2.Any || deps.as_array().len >= list.as_array().len
			|| (kind == 'input' && deps.as_array().len != 0) {
			return error('Invalid workflow dependencies')
		}
		mut seen := map[string]bool{}
		for dep in deps.as_array() {
			if dep !is string || dep.str() in seen {
				return error('Invalid or duplicate dependency')
			}
			seen[dep.str()] = true
		}
		nodes[id] = node
		if kind == 'agent' { workers << id } else { gates[kind] = id }
	}
	if gates.len != 5 || workers.len == 0 {
		return error('Missing required workflow node kind')
	}
	input := gates['input']
	inputs := plan_fields(nodes[input])!
	for _, kind in inputs {
		if kind !is string || kind.str() !in plan_types {
			return error('Invalid workflow input type')
		}
	}
	outputs := plan_fields(nodes[gates['output']])!
	requires := {
		'context':  'input'
		'security': 'context'
		'agent':    'security'
		'exit':     'output'
	}
	order := sorted_keys(nodes.keys())
	mut reach := map[string]map[string]bool{}
	mut result := []map[string]json2.Any{}
	for result.len < nodes.len {
		before := result.len
		for id in order {
			if id in reach { continue }
			node := nodes[id]
			deps := string_list(node, 'needs')
			if deps.any(it !in reach) { continue }
			mut ancestors := map[string]bool{}
			for dep in deps {
				ancestors[dep] = true
				for key, _ in reach[dep] { ancestors[key] = true }
			}
			kind := str_field(node, 'kind')
			if required := requires[kind] {
				if gates[required] !in ancestors { return error('Workflow bypasses ' + required) }
			}
			match kind {
				'context', 'agent' { plan_skill(b, node, ancestors, input, inputs)! }
				'security' {
					guard := str_field(node, 'agent')
					minimum := field(node, 'minEvidence')
					if guard == '' || guard != b.security_agent || guard == b.master
						|| guard !in b.agents || b.agents[guard].len != 0
						|| !schema_type(minimum, 'integer') || minimum.f64() < 0 || minimum.f64() > 50
						|| field(node, 'requireClean') !is bool {
						return error('Invalid security agent or checks')
					}
				}
				'output' {
					if workers.any(it !in ancestors) { return error('Unreachable workflow worker') }
					for _, v in outputs {
						item := plan_object(v, ['path', 'type'])!
						wanted := str_field(item, 'type')
						if wanted !in plan_types { return error('Invalid workflow output type') }
						plan_binding(str_field(item, 'path'), ancestors, input, inputs, wanted)!
					}
				}
				'exit' { plan_exit(node, outputs)! }
				else {}
			}
			reach[id] = ancestors
			result << node
		}
		if result.len == before { return error('Cycle or unknown dependency in workflow') }
	}
	return result
}
