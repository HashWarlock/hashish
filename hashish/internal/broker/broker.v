module broker

import hashish.internal.catalog { Catalog, GraphBuilder }
import hashish.internal.contracts
import hashish.internal.extensions
import hashish.internal.guidance
import hashish.internal.references
import hashish.internal.model { Graph, digest, field, registry_entries, sorted_keys, str_field, string_list, strings_any, valid_principal }
import hashish.internal.schema { catalog_schema, missing_fields }
import hashish.internal.security { load_packs, outcome_matches }
import json2

pub const harness_tools = ['context.query', 'context.get', 'context.build', 'case.get', 'case.open',
	'case.message', 'case.decide', 'case.close', 'memory.record', 'catalog.compare', 'catalog.review',
	'catalog.publish', 'vroom.read', 'vroom.stats', 'vroom.handoff', 'vroom.write', 'vroom.context', 'vroom.run', 'vroom.generate', 'map.view', 'map.comment', 'map.review', 'map.layout']

pub const management_tools = ['case.open', 'case.message', 'case.decide', 'case.close', 'memory.record',
	'catalog.publish', 'vroom.write', 'vroom.run', 'vroom.generate', 'map.comment', 'map.review', 'map.layout']

pub struct Skill {
pub:
	description string
	steps       []string
	backend     string
	worker      extensions.Manifest
}

pub struct Broker {
	// A principal's limit applies to every call, including delegated
	// workflow nodes. Keep the original registry for static planning.
	limited  bool
	selected map[string]bool
pub:
	product_id     string
	master         string
	agents         map[string][]string
	skills         map[string]Skill
	mcps           []string
	pin            string
	denied         map[string]string
	controls       Graph
	security_agent string
	packs map[string]json2.Any
}

fn subset(values []string, permitted []string, group string) ! {
	for value in values {
		if value !in permitted {
			return error('Unapproved or unknown ${group}: ${value}')
		}
	}
}

// Each standard clause produces a traceable directive and independently addressable
// rules. An absent collection cannot satisfy a wildcard security requirement.
fn compile_controls(product map[string]json2.Any, directives []json2.Any, known_tools []string) !(Graph, map[string]string) {
	spec := catalog_schema($embed_file('@VMODROOT/schemas/product.schema.json').to_string())!
	id := str_field(field(product, 'meta').as_map(), 'id')
	mut b := GraphBuilder{ main_id: 'product:' + id }
	mut denied := map[string]string{}
	for i, value in directives {
		d := value.as_map()
		key := str_field(d, 'id')
		statement := str_field(d, 'statement')
		paths := string_list(d, 'requires')
		always := string_list(d, 'deny')
		conditional := string_list(d, 'denyIfMissing')
		subset(always, known_tools, 'directive tool')!
		subset(conditional, known_tools, 'directive tool')!
		if paths.len == 0 && (conditional.len > 0 || always.len == 0) {
			return error('Directive ${key} needs a requirement or an unconditional denial')
		}
		source := 'policy#/directives/${i}'
		parent := b.own('enforces', 'directive', key, str_field(d, 'standard'), value, source)!
		for tool in always {
			denied[tool] = parent
		}
		for j, path in paths {
			spec.check_path(path)!
			mut missing := map[string]bool{}
			if path.contains('.*') {
				missing_fields(product, path.all_before('.*').split('.'), '', mut missing)
			}
			missing_fields(product, path.split('.'), '', mut missing)
			rule := b.add('rule', 'security/${key}/${j}', statement, {
				'standard':      field(d, 'standard')
				'requires':      json2.Any(path)
				'missing':       json2.Any(strings_any(sorted_keys(missing.keys())))
				'denyIfMissing': field(d, 'denyIfMissing')
			}, source + '/requires/${j}')!
			b.link(parent, 'activates', rule)
			if missing.len > 0 {
				for tool in conditional { denied[tool] = rule }
			}
		}
		for j, tool in always {
			rule := b.add('rule', 'security/${key}/deny/${j}', statement, {
				'standard': field(d, 'standard')
				'deny':     json2.Any(tool)
			}, source + '/deny/${j}')!
			b.link(parent, 'activates', rule)
		}
	}
	return b.snapshot(map[string]json2.Any{}, ''), denied
}

pub fn supported_steps(steps []string) bool {
	return contracts.skill_composition(steps.len, steps[0] or { '' }, steps[1] or { '' })
}

// Reject an inconsistent registry before starting any tool. In particular a
// skill may not smuggle in a new tool, executable, backend, or write privilege.
pub fn new_broker(c Catalog, policy map[string]json2.Any) !Broker {
	spec := catalog_schema($embed_file('@VMODROOT/schemas/harness.schema.json').to_string())!
	spec.validate(policy, 'harness policy')!
	id := str_field(policy, 'productId')
	if id != str_field(field(c.product, 'meta').as_map(), 'id') {
		return error('Policy is for a different product')
	}
	tools := string_list(policy, 'tools')
	chains := string_list(policy, 'toolchains')
	management := string_list(policy, 'productManagement')
	mcps := string_list(policy, 'mcps')
	workers := extensions.registry(policy, tools, chains)!
	// IDs enter discovery, shared task records and per-model accounting.
	// Reject credential markers before exposing the registry to any actor.
	for _, worker in workers {
		for model_id in worker.model_ids {
			if !outcome_matches('noCredentials', json2.Any(json2.null), json2.Any(model_id)) {
				return error('Model identifier contains a potential credential')
			}
		}
	}
	mut known_tools := harness_tools.clone()
	known_tools << workers.keys()
	subset(tools, known_tools, 'tool')!
	subset(chains, ['v-native', 'node-drivers', 'extension-v1'], 'toolchain')!
	subset(['v-native'], chains, 'toolchain')!
	subset(management, management_tools, 'product management action')!
	subset(mcps, ['hashstack.harness'], 'MCP')!
	mut skills := map[string]Skill{}
	for name, value in field(policy, 'skills').as_map() {
		if name.starts_with('workflow.') { return error('Reserved workflow prefix') }
		def := value.as_map()
		steps := string_list(def, 'steps')
		backend := str_field(def, 'backend')
		subset(steps, tools, 'tool')!
		subset(steps.filter(it in management_tools), management, 'product management action')!
		first := steps[0] or { '' }
		if worker := workers[first] {
			if !contracts.extension_composition(worker.kind, steps.len, steps[1] or { '' }, backend) {
				return error('Unsupported extension composition: ' + name)
			}
		} else if !supported_steps(steps) {
			return error('Unsupported skill composition: ' + name)
		} else if !contracts.skill_backend_allowed(first, backend, 'node-drivers' in chains) {
			if backend == '' { return error('Missing backend: ' + name) }
			if first != 'catalog.review' { return error('Unexpected backend: ' + name) }
			return error('Unapproved or unknown toolchain: node-drivers')
		}
		skills[name] = Skill{str_field(def, 'description'), steps, backend, workers[first]}
	}
	mut agents := map[string][]string{}
	for agent, value in field(policy, 'agents').as_map() {
		grants := value.as_array().map(it.str())
		subset(grants, skills.keys(), 'skill')!
		agents[agent] = grants
	}
	master := str_field(policy, 'master')
	if master !in agents { return error('Master must be a registered agent') }
	validate_roles(policy, skills)!
	controls, mut denied := compile_controls(c.product, field(policy, 'directives').as_array(), known_tools)!
	if string_list(field(c.product, 'quality').as_map(), 'missingMustFields').len > 0 {
		denied['catalog.publish'] = 'standards.json'
	}
	packs := load_packs(c.root, policy)!
	// Include all policy sources so repository edits cannot silently relax controls.
	fingerprint := digest(json2.Any({
		'registry':  json2.Any(policy)
		'guidanceCatalog': json2.Any(guidance.catalog_digest())
		'securityPacks': json2.Any(packs)
		'standards': json2.Any(c.standards)
		'traits':    field(c.product, 'traits')
	}))
	security_agent := str_field(policy, 'securityAgent')
	if security_agent != '' && !contracts.dedicated_security_agent(security_agent in agents,
		security_agent == master, agents[security_agent].len) {
		return error('Security agent must be a dedicated registered agent without skills')
	}
	has_workflows := registry_entries(policy, 'workflows').len > 0
	for user, bindings in registry_entries(policy, 'principals') {
		if !valid_principal(user) { return error('Invalid principal digest') }
		grants := bindings.as_map()
		references.validate_policy(id, grants)!
		bound := string_list(grants, 'agents')
		subset(bound, agents.keys(), 'agent')!
		workflow_only := field(grants, 'workflowOnly').bool()
		sole_master := bound == [master]
		if !contracts.principal_assignment_allowed(workflow_only, sole_master, has_workflows,
			security_agent in bound) {
			if workflow_only && (!sole_master || !has_workflows) {
				return error('Workflow-only access requires the master agent and a registered workflow')
			}
			return error('The security agent cannot be assigned to a user')
		}
	}
	return Broker{
		product_id:     id
		master:         master
		agents:         agents
		skills:         skills
		mcps:           mcps
		pin:            fingerprint
		denied:         denied
		controls:       controls
		security_agent: security_agent
		packs:          packs
	}
}

pub fn (b Broker) authorize(actor string, name string) !Skill {
	skill := b.skills[name] or { Skill{} }
	eligible := contracts.rbac_intersection(actor in b.agents, b.limited, name in b.selected)
	verdict := contracts.skill_decision(eligible, actor == b.master, name in b.agents[actor],
		name in b.skills, skill.steps.map(it in b.denied))
	match verdict {
		0 { return skill }
		contracts.skill_not_granted { return error('Skill not granted to this agent') }
		contracts.skill_not_registered { return error('Unregistered skill') }
		contracts.skill_invalid_steps { return error('Unsupported skill composition: ' + name) }
		else {
			tool := skill.steps[verdict - 1]
			return error('${tool} denied by ${b.denied[tool]}')
		}
	}
}

pub fn (b Broker) permits(actor string, tool string) bool {
	for name, skill in b.skills {
		if tool !in skill.steps { continue }
		b.authorize(actor, name) or { continue }
		return true
	}
	return false
}
