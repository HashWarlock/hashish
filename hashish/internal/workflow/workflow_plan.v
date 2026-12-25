module workflow

import hashish.internal.broker { Broker, Skill }
import hashish.internal.contracts
import hashish.internal.model { field, plan_field, plan_id, sorted_keys, str_field, string_list }
import hashish.internal.routing
import hashish.internal.schema { catalog_blank, schema_type }
import json2

const plan_types = ['string', 'integer', 'boolean', 'object', 'array']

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

struct PlanSources {
	bits  map[string]u32
	typed map[string]map[string]json2.Any
}

// Paths can only read upstream results. Check input and extension output types at review
// time and leave selectors into dynamic results to runtime validation.
fn plan_binding(path string, ancestors u32, sources PlanSources, wanted string) ! {
	if path == '' { return error('Missing workflow binding') }
	keys := path.split('.')
	fields := sources.typed[keys[0]]
	typed := keys[0] in sources.typed
	kind := if keys.len == 1 { 'object' } else { str_field(fields, keys[1]) }
	upstream, allowed := contracts.graph_binding(ancestors, sources.bits[keys[0]],
		typed, keys.len, kind, kind == wanted)
	if !upstream { return error('Binding must reference an ancestor node') }
	if !allowed { return error('Unknown or incompatible workflow binding') }
	for key in keys[1..] {
		if !plan_field(key) && !(key.len in 1 .. 10 && key.bytes().all(it.is_digit())
			&& key.int().str() == key) {
			return error('Invalid workflow selector')
		}
	}
}

fn plan_skill(b Broker, node map[string]json2.Any, ancestors u32, sources PlanSources) ! {
	actor := str_field(node, 'agent')
	name := str_field(node, 'skill')
	skill := b.skills[name] or { Skill{} }
	// Direct map discovery includes pending, rejected and stale discussion.
	if skill.steps.any(it.starts_with('vroom.')) { return error('Vroom sessions require direct access') }
	if 'map.view' in skill.steps { return error('Raw map discussion cannot enter a workflow') }
	worker := contracts.PlanWorker{
		registered: actor in b.agents
		master:     actor == b.master
		security:   actor == b.security_agent
		granted:    name in b.agents[actor]
		known:      name in b.skills
		steps:      skill.steps.len
		writes:     skill.steps.any(it in broker.management_tools)
	}
	first := skill.steps[0] or { '' }
	match contracts.graph_worker_decision(worker, str_field(node, 'kind'), first) {
		contracts.worker_allowed {}
		contracts.worker_unknown_skill { return error('Unknown workflow skill') }
		contracts.worker_invalid_steps { return error('Workflow skills must be read-only') }
		contracts.worker_invalid_context { return error('Context node requires the context.build tool') }
		else { return error('Workflow worker or grant unavailable') }
	}
	spec := skill.input_schema()
	args := field(node, 'args')
	if args !is map[string]json2.Any || string_list(spec, 'required').any(it !in args.as_map()) {
		return error('Missing workflow arguments')
	}
	properties := field(spec, 'properties').as_map()
	for key, _ in args.as_map() {
		prop := properties[key] or { return error('Unknown workflow argument') }
		plan_binding(str_field(args.as_map(), key), ancestors, sources,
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
		if !contracts.exit_criterion_valid(op, kind, criterion.len, 'value' in criterion,
			exit_operand_matches(field(criterion, 'value'), kind)) {
			return error('Invalid exit criterion for ' + key)
		}
	}
}

pub struct Plan {
pub:
	nodes  []map[string]json2.Any
	routes routing.Table
}

fn plan_output(value json2.Any, ancestors u32, sources PlanSources, routes routing.Table) ! {
	multiple := 'paths' in value.as_map()
	item := plan_object(value, if multiple { ['paths', 'type'] } else { ['path', 'type'] })!
	wanted := str_field(item, 'type')
	if wanted !in plan_types { return error('Invalid workflow output type') }
	mut paths := [str_field(item, 'path')]
	if multiple {
		list := field(item, 'paths')
		if list !is []json2.Any || list.as_array().len !in 2 .. 33 || list.as_array().any(it !is string) {
			return error('Expected output paths for each alternative')
		}
		paths = string_list(item, 'paths')
	}
	for path in paths {
		plan_binding(path, ancestors, sources, wanted)!
	}
	routes.check_projection(paths)!
}

// Compile a bounded DAG in deterministic dependency order. A source appearing
// earlier in the array conveys no authority. Each gate must be an ancestor.
pub fn workflow_plan(b Broker, name string, definition json2.Any) !Plan {
	mut properties := ['description', 'nodes']
	mut edges := []json2.Any{}
	if 'edges' in definition.as_map() {
		properties << 'edges'
		raw := field(definition.as_map(), 'edges')
		if raw !is []json2.Any || raw.as_array().len !in 1 .. 28 {
			return error('Expected 1 to 27 workflow edges')
		}
		edges = raw.as_array()
	}
	spec := plan_object(definition, properties)!
	list := field(spec, 'nodes')
	if !plan_id(name) || catalog_blank(str_field(spec, 'description')) || list !is []json2.Any
		|| list.as_array().len !in 6 .. 33 {
		return error('Expected a named workflow with 6 to 32 nodes')
	}
	mut nodes := map[string]map[string]json2.Any{}
	mut gates := map[string]string{}
	mut bits := map[string]u32{}
	mut workers := u32(0)
	for index, value in list.as_array() {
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
		bits[id] = contracts.graph_node_bit(index)
		if kind == 'agent' { workers |= bits[id] } else { gates[kind] = id }
	}
	if gates.len != 5 || workers == 0 {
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
	mut typed := {input: inputs}
	for id, node in nodes {
		if str_field(node, 'kind') != 'agent' { continue }
		skill := b.skills[str_field(node, 'skill')] or { continue }
		if skill.worker.kind in ['tool', 'exporter'] {
			typed[id] = skill.worker.output
		} else if skill.worker.kind == 'connector' {
			// The engine returns its review, never the raw worker records.
			typed[id] = {
				'reviewDigest': json2.Any('string')
				'productId':    json2.Any('string')
				'backend':      json2.Any('string')
				'recordCount':  json2.Any('integer')
				'updates':      json2.Any('array')
			}
		}
	}
	sources := PlanSources{bits, typed}
	routes := routing.compile(b, edges, nodes, typed, bits, workers)!
	required := contracts.PlanGates{
		input:    bits[input]
		context:  bits[gates['context']]
		security: bits[gates['security']]
		workers:  workers
		output:   bits[gates['output']]
	}
	order := sorted_keys(nodes.keys())
	mut reach := map[string]u32{}
	mut placed := u32(0)
	mut result := []map[string]json2.Any{}
	for result.len < nodes.len {
		before := placed
		for id in order {
			if id in reach { continue }
			node := nodes[id]
			mut ancestors := u32(0)
			for dep in string_list(node, 'needs') {
				bit := bits[dep] or { return error('Cycle or unknown dependency in workflow') }
				// Pending nodes have no closure yet. Their own bit blocks placement.
				ancestors = contracts.graph_join(ancestors, bit, reach[dep])
			}
			kind := str_field(node, 'kind')
			next, bypass := contracts.graph_advance(required, kind, placed, bits[id], ancestors)
			if bypass {
				if kind == 'output' { return error('Unreachable workflow worker') }
				gate := match kind {
					'context' { 'input' }
					'security' { 'context' }
					'agent' { 'security' }
					'exit' { 'output' }
					else { return error('Invalid workflow dependencies') }
				}
				return error('Workflow bypasses ' + gate)
			}
			if next == placed { continue }
			match kind {
				'context', 'agent' { plan_skill(b, node, ancestors, sources)! }
				'security' {
					guard := str_field(node, 'agent')
					minimum := field(node, 'minEvidence')
					if guard == '' || guard != b.security_agent
						|| !contracts.dedicated_security_agent(guard in b.agents, guard == b.master, b.agents[guard].len)
						|| !schema_type(minimum, 'integer') || minimum.f64() < 0 || minimum.f64() > 50
						|| field(node, 'requireClean') !is bool {
						return error('Invalid security agent or checks')
					}
				}
				'output' {
					for _, v in outputs {
						plan_output(v, ancestors, sources, routes)!
					}
				}
				'exit' { plan_exit(node, outputs)! }
				else {}
			}
			reach[id] = ancestors
			placed = next
			result << node
		}
		if placed == before { return error('Cycle or unknown dependency in workflow') }
	}
	return Plan{result, routes}
}
