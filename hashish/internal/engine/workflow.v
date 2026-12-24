module engine

import hashish.internal.contracts
import hashish.internal.model { field, registry_entries, sorted_keys, str_field, string_list }
import hashish.internal.schema { CatalogSchema, schema_type }
import hashish.internal.security { outcome_integer }
import hashish.internal.workflow { output_value, workflow_exit, workflow_input_schema }
import json2
import time

fn (h Harness) available(actor string, plan []map[string]json2.Any) ! {
	b := h.broker
	guard := b.security_agent
	dedicated := guard != '' && guard == h.security.id
		&& contracts.dedicated_security_agent(guard in b.agents, guard == b.master, b.agents[guard].len)
	if !contracts.workflow_admission(actor in b.agents, actor == b.master, dedicated, plan.len) {
		return error('Invalid workflow plan or agent assignment')
	}
	for node in plan {
		if 'skill' in node {
			h.broker.authorize(str_field(node, 'agent'), str_field(node, 'skill'))!
		}
	}
}

fn (h Harness) discovery(actor string, workflow_only bool) json2.Any {
	contract := h.broker.contract(actor)
	permitted := h.map_skills(actor, workflow_only)
	mut tools := []json2.Any{}
	for item in field(contract.as_map(), 'tools').as_array() {
		if workflow_only { continue }
		skill := h.broker.skills[str_field(item.as_map(), 'name')]
		if skill.steps.len == 1 && skill.steps[0].starts_with('vroom.') && skill.steps[0] !in permitted {
			continue
		}
		tools << item
	}
	if actor != h.broker.master { return {'tools': json2.Any(tools)} }
	workflows := registry_entries(h.registry, 'workflows')
	for name in sorted_keys(h.plans.keys()) {
		plan := h.plans[name].nodes
		h.available(actor, plan) or { continue }
		mut tool := {
			'name':        json2.Any('workflow.' + name)
			'description': field(field(workflows, name).as_map(), 'description')
			'inputSchema': json2.Any(workflow_input_schema(plan.first()))
			'annotations': json2.Any({
				'readOnlyHint': json2.Any(true)
			})
		}
		if !workflow_only {
			hints := h.stage_hints(name) or { continue }
			tool['_meta'] = json2.Any({'hashish.dev/advisoryStages': hints})
		}
		tools << json2.Any(tool)
	}
	return {
		'tools': json2.Any(tools)
	}
}

// The dedicated security agent evaluates complete policy state independently
// of which rules fit in the prompt. The broker always checks each actual call.
fn (h Harness) security_gate(node map[string]json2.Any, context json2.Any) !json2.Any {
	agent := str_field(node, 'agent')
	assigned := agent != '' && agent == h.broker.security_agent && agent == h.security.id
	evidence := field(context.as_map(), 'evidence')
	count := if evidence is []json2.Any { evidence.len } else { -1 }
	clean := field(node, 'requireClean').bool()
	minimum := field(node, 'minEvidence')
	if field(node, 'requireClean') !is bool || !outcome_integer(minimum) || minimum.f64() < 0 || minimum.f64() > 50 {
		return error('Invalid security checks')
	}
	quality := field(h.product, 'quality').as_map()
	dirty_catalog := clean && string_list(quality, 'missingMustFields').len > 0
	missing_controls := clean && h.broker.controls.nodes.any(it.kind == 'rule'
		&& string_list(it.data.as_map(), 'missing').len > 0)
	match contracts.security_decision(assigned, count, minimum.int(), clean, dirty_catalog, missing_controls) {
		contracts.gate_approved {}
		contracts.gate_agent { return error('Invalid security agent') }
		contracts.gate_evidence { return error('Security agent requires more context evidence') }
		else { return error('Security agent found unmet requirements') }
	}
	return {
		'approved':      json2.Any(true)
		'evidenceCount': json2.Any(count)
	}
}

fn (h Harness) evaluate_node(host Host, node map[string]json2.Any, input map[string]json2.Any,
	results map[string]json2.Any, context json2.Any, output json2.Any, mut run WorkflowRun) !json2.Any {
	kind := str_field(node, 'kind')
	match kind {
		'input' {
			spec := CatalogSchema{ root: json2.Any(workflow_input_schema(node)) }
			spec.validate(input, 'workflow input')!
			return input
		}
		'context', 'agent' {
			args := h.worker_arguments(host, node, results, mut run)!
			worker := Host{ ...host, actor: str_field(node, 'agent'), node: str_field(node, 'id') }
			return h.invoke(worker, str_field(node, 'skill'), args)!
		}
		'security' { return h.security_gate(node, context)! }
		'output' {
			mut projected := map[string]json2.Any{}
			for key, spec in field(node, 'fields').as_map() {
				value := output_value(results, spec.as_map())!
				if !schema_type(value, str_field(spec.as_map(), 'type')) {
					return error('Workflow output type mismatch for ' + key)
				}
				projected[key] = value
			}
			return projected
		}
		'exit' { return json2.Any(workflow_exit(field(node, 'criteria'), output)!) }
		else { return error('Unknown workflow node') }
	}
}

fn (h Harness) run_workflow(host Host, name string, input map[string]json2.Any) !json2.Any {
	trace := host.trace
	timer := time.new_stopwatch()
	if host.actor != h.broker.master || name !in h.plans {
		trace.event(host.actor, 'workflow.unknown', '', 'denied', timer)!
		return error('A registered workflow and master identity are required')
	}
	plan := h.plans[name].nodes
	action := 'workflow.' + name
	h.available(host.actor, plan) or {
		trace.event(host.actor, action, '', 'denied', timer)!
		return err
	}
	trace.event(host.actor, action, '', 'started', timer)!
	trace.event(h.security.id, 'policy.' + h.broker.pin, '', 'success', timer)!
	mut results := map[string]json2.Any{}
	mut records := []json2.Any{}
	mut context := json2.Any(json2.null)
	mut output := json2.Any(json2.null)
	mut exit_approved := false
	table := h.plans[name].routes
	mut run := WorkflowRun{ name: name, routes: table.start() }
	for node in plan {
		id := str_field(node, 'id')
		kind := str_field(node, 'kind')
		if run.routes.skipped(id) { continue }
		if kind in ['agent', 'context', 'exit'] {
			h.recheck_roles(host) or {
				trace.event(host.actor, action, '', 'denied', timer)!
				return error('Workflow access changed')
			}
		}
		if !contracts.workflow_slot(kind, results.len, table.active) || id in results
			|| !run.routes.ready(id, string_list(node, 'needs'), kind == 'output') {
			trace.event(host.actor, action, '', 'denied', timer)!
			return error('Invalid workflow execution order')
		}
		agent := if 'agent' in node { str_field(node, 'agent') } else { host.actor }
		label := if 'skill' in node { 'skill.' + str_field(node, 'skill') } else { 'node.' + kind }
		clock := time.new_stopwatch()
		trace.event(agent, label, id, 'started', clock)!
		data := h.evaluate_node(host, node, input, results, context, output, mut run) or {
			outcome := if kind == 'security' { 'denied' } else { 'failure' }
			trace.event(agent, label, id, outcome, clock)!
			trace.event(host.actor, action, '', outcome, timer)!
			return error('Workflow stopped at ${id}: ${err.msg()}')
		}
		h.security.enforce(name, node, data, context, records, results.keys(), trace) or {
			trace.event(agent, label, id, 'denied', clock)!
			trace.event(host.actor, action, '', 'denied', timer)!
			return error('Workflow stopped at ${id}: ${err.msg()}')
		}
		if kind == 'agent' && h.broker.skills[str_field(node, 'skill')].steps.last() == 'context.get' {
			records << data
		}
		trace.event(agent, label, id, 'success', clock)!
		run.record(host, h.broker.pin, id, data) or {
			trace.event(host.actor, action, '', 'failure', timer)!
			return error('Workflow stopped at ${id}: ${err.msg()}')
		}
		results[id] = data
		if kind == 'context' { context = data }
		if kind == 'output' { output = data }
		if kind == 'exit' { exit_approved = data is bool && data.bool() }
	}
	fields := if output is map[string]json2.Any { output.len } else { 0 }
	if run.inbox.len != 0 || !run.routes.complete() || !contracts.workflow_can_release(table.active, results.len, fields, exit_approved) {
		trace.event(host.actor, action, '', 'denied', timer)!
		return error('Workflow did not complete an approved exit')
	}
	trace.event(host.actor, action, '', 'success', timer)!
	return {
		'workflow': json2.Any(name)
		'traceId':  trace.id
		'status':   'completed'
		'output':   output
	}
}
