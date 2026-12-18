module hashish

import json2
import time

// Graphs are compiled only from the approved registry. A request supplies
// input values, never edges, agents, executable code or exit conditions.
fn workflow_input_schema(node map[string]json2.Any) map[string]json2.Any {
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

fn (h Harness) available(plan []map[string]json2.Any) ! {
	for node in plan {
		if 'skill' in node {
			h.broker.authorize(str_field(node, 'agent'), str_field(node, 'skill'))!
		}
	}
}

fn (h Harness) discovery(actor string, workflow_only bool) json2.Any {
	contract := h.broker.contract(actor)
	if actor != h.broker.master { return contract }
	mut tools := field(contract.as_map(), 'tools').as_array().clone()
	if workflow_only { tools.clear() }
	workflows := field(h.registry, 'workflows').as_map()
	for name in sorted_keys(h.plans.keys()) {
		plan := h.plans[name]
		h.available(plan) or { continue }
		tools << json2.Any({
			'name':        json2.Any('workflow.' + name)
			'description': field(field(workflows, name).as_map(), 'description')
			'inputSchema': json2.Any(workflow_input_schema(plan.first()))
			'annotations': json2.Any({
				'readOnlyHint': json2.Any(true)
			})
		})
	}
	return {
		'tools': json2.Any(tools)
	}
}

fn workflow_value(results map[string]json2.Any, path string) !json2.Any {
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

fn workflow_passes(criterion map[string]json2.Any, value json2.Any) bool {
	expected := field(criterion, 'value')
	return match str_field(criterion, 'op') {
		'nonempty' {
			match value {
				string { !catalog_blank(value) }
				[]json2.Any { value.len > 0 }
				map[string]json2.Any { value.len > 0 }
				else { false }
			}
		}
		'equals' { render(value, .canonical) == render(expected, .canonical) }
		'atLeast' { value.f64() >= expected.f64() }
		else { false }
	}
}

// The dedicated security agent evaluates complete policy state independently
// of which rules fit in the prompt. The broker always checks each actual call.
fn (h Harness) security_gate(node map[string]json2.Any, context json2.Any) !json2.Any {
	if str_field(node, 'agent') != h.broker.security_agent {
		return error('Invalid security agent')
	}
	evidence := field(context.as_map(), 'evidence')
	if evidence !is []json2.Any || evidence.as_array().len < field(node, 'minEvidence').int() {
		return error('Security agent requires more context evidence')
	}
	if field(node, 'requireClean').bool() {
		quality := field(h.product, 'quality').as_map()
		if string_list(quality, 'missingMustFields').len > 0
			|| h.broker.controls.nodes.any(it.kind == 'rule' && string_list(it.data.as_map(), 'missing').len > 0) {
			return error('Security agent found unmet requirements')
		}
	}
	return {
		'approved':      json2.Any(true)
		'evidenceCount': json2.Any(evidence.as_array().len)
	}
}

fn (h Harness) evaluate_node(host Host, node map[string]json2.Any, input map[string]json2.Any,
	results map[string]json2.Any, context json2.Any, output json2.Any) !json2.Any {
	kind := str_field(node, 'kind')
	match kind {
		'input' {
			schema := CatalogSchema{ root: json2.Any(workflow_input_schema(node)) }
			schema.validate(input, 'workflow input')!
			return input
		}
		'context', 'agent' {
			mut args := map[string]json2.Any{}
			for key, path in field(node, 'args').as_map() {
				args[key] = workflow_value(results, path.str())!
			}
			worker := Host{ ...host, actor: str_field(node, 'agent') }
			return h.invoke(worker, str_field(node, 'skill'), args)!
		}
		'security' { return h.security_gate(node, context)! }
		'output' {
			mut projected := map[string]json2.Any{}
			for key, spec in field(node, 'fields').as_map() {
				value := workflow_value(results, str_field(spec.as_map(), 'path'))!
				if !schema_type(value, str_field(spec.as_map(), 'type')) {
					return error('Workflow output type mismatch for ' + key)
				}
				projected[key] = value
			}
			return projected
		}
		'exit' {
			for test in field(node, 'criteria').as_array() {
				key := str_field(test.as_map(), 'field')
				if !workflow_passes(test.as_map(), field(output.as_map(), key)) {
					return error('Exit criterion failed for ' + key)
				}
			}
			return json2.Any(true)
		}
		else { return error('Unknown workflow node') }
	}
}

fn (h Harness) run_workflow(host Host, name string, input map[string]json2.Any, trace RunTrace) !json2.Any {
	timer := time.new_stopwatch()
	if host.actor != h.broker.master || name !in h.plans {
		trace.event(host.actor, 'workflow.unknown', '', 'denied', timer)!
		return error('A registered workflow and master identity are required')
	}
	plan := h.plans[name]
	action := 'workflow.' + name
	h.available(plan) or {
		trace.event(host.actor, action, '', 'denied', timer)!
		return err
	}
	trace.event(host.actor, action, '', 'started', timer)!
	trace.event(h.security.id, 'policy.' + h.broker.pin, '', 'success', timer)!
	mut results := map[string]json2.Any{}
	mut records := []json2.Any{}
	mut context := json2.Any(json2.null)
	mut output := json2.Any(json2.null)
	for node in plan {
		id := str_field(node, 'id')
		kind := str_field(node, 'kind')
		agent := if 'agent' in node { str_field(node, 'agent') } else { host.actor }
		label := if 'skill' in node { 'skill.' + str_field(node, 'skill') } else { 'node.' + kind }
		clock := time.new_stopwatch()
		trace.event(agent, label, id, 'started', clock)!
		data := h.evaluate_node(host, node, input, results, context, output) or {
			outcome := if kind == 'security' { 'denied' } else { 'failure' }
			trace.event(agent, label, id, outcome, clock)!
			trace.event(host.actor, action, '', outcome, timer)!
			return error('Workflow stopped at ${id}: ${err.msg()}')
		}
		h.security.enforce(name + '/' + id, id, data, context, records, results.keys(), trace) or {
			trace.event(agent, label, id, 'denied', clock)!
			trace.event(host.actor, action, '', 'denied', timer)!
			return error('Workflow stopped at ${id}: ${err.msg()}')
		}
		if kind == 'agent' && h.broker.skills[str_field(node, 'skill')].steps.last() == 'context.get' {
			records << data
		}
		trace.event(agent, label, id, 'success', clock)!
		results[id] = data
		if kind == 'context' { context = data }
		if kind == 'output' { output = data }
	}
	// Structural validation guarantees a single terminal exit and no orphan work.
	trace.event(host.actor, action, '', 'success', timer)!
	return {
		'workflow': json2.Any(name)
		'traceId':  trace.id
		'status':   'completed'
		'output':   output
	}
}
