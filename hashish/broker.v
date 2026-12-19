module hashish

import json2

const harness_tools = ['context.query', 'context.get', 'context.build', 'case.get', 'case.open',
	'case.message', 'case.decide', 'case.close', 'memory.record', 'catalog.compare', 'catalog.review',
	'catalog.publish']

const management_tools = ['case.open', 'case.message', 'case.decide', 'case.close', 'memory.record',
	'catalog.publish']

struct Skill {
	description string
	steps       []string
	backend     string
}

struct Broker {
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

fn string_list(obj map[string]json2.Any, name string) []string {
	if name !in obj { return []string{} }
	return field(obj, name).as_array().map(it.str())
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
fn compile_controls(product map[string]json2.Any, directives []json2.Any) !(Graph, map[string]string) {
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
		subset(always, harness_tools, 'directive tool')!
		subset(conditional, harness_tools, 'directive tool')!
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

fn supported_steps(steps []string) bool {
	if steps.len == 1 { return steps[0] != 'catalog.publish' }
	if steps == ['catalog.review', 'catalog.publish'] { return true }
	return steps.len == 2 && steps[0] in ['catalog.review', 'catalog.compare']
		&& steps[1] in ['context.build', 'context.query', 'context.get']
}

// Reject an inconsistent registry before starting any tool. In particular a
// skill may not smuggle in a new tool, executable, backend, or write privilege.
fn new_broker(c Catalog, policy map[string]json2.Any) !Broker {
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
	subset(tools, harness_tools, 'tool')!
	subset(chains, ['v-native', 'node-drivers'], 'toolchain')!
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
		if !supported_steps(steps) {
			return error('Unsupported skill composition: ' + name)
		}
		if steps[0] == 'catalog.review' {
			if backend == '' { return error('Missing backend: ' + name) }
			subset(['node-drivers'], chains, 'toolchain')!
		} else if backend != '' {
			return error('Unexpected backend: ' + name)
		}
		skills[name] = Skill{str_field(def, 'description'), steps, backend}
	}
	mut agents := map[string][]string{}
	for agent, value in field(policy, 'agents').as_map() {
		grants := value.as_array().map(it.str())
		subset(grants, skills.keys(), 'skill')!
		agents[agent] = grants
	}
	master := str_field(policy, 'master')
	if master !in agents { return error('Master must be a registered agent') }
	controls, mut denied := compile_controls(c.product, field(policy, 'directives').as_array())!
	if string_list(field(c.product, 'quality').as_map(), 'missingMustFields').len > 0 {
		denied['catalog.publish'] = 'standards.json'
	}
	packs := load_packs(c.root, policy)!
	// Include all policy sources so repository edits cannot silently relax controls.
	fingerprint := digest(json2.Any({
		'registry':  json2.Any(policy)
		'securityPacks': json2.Any(packs)
		'standards': json2.Any(c.standards)
		'traits':    field(c.product, 'traits')
	}))
	security_agent := str_field(policy, 'securityAgent')
	if security_agent != '' && (security_agent == master || security_agent !in agents
		|| agents[security_agent].len != 0) {
		return error('Security agent must be a dedicated registered agent without skills')
	}
	for user, bindings in field(policy, 'principals').as_map() {
		if !valid_principal(user) { return error('Invalid principal digest') }
		grants := bindings.as_map()
		subset(string_list(grants, 'agents'), agents.keys(), 'agent')!
		if field(grants, 'workflowOnly').bool() && (string_list(grants, 'agents') != [master]
			|| field(policy, 'workflows').as_map().len == 0) {
			return error('Workflow-only access requires the master agent and a registered workflow')
		}
		if security_agent in string_list(grants, 'agents') {
			return error('The security agent cannot be assigned to a user')
		}
	}
	return Broker{id, master, agents, skills, mcps, fingerprint, denied, controls, security_agent, packs}
}

fn (b Broker) authorize(actor string, name string) !Skill {
	if !agent_has_grant(actor in b.agents, actor == b.master, name in b.agents[actor]) {
		return error('Skill not granted to this agent')
	}
	skill := b.skills[name] or { return error('Unregistered skill') }
	for tool in skill.steps {
		if control := b.denied[tool] {
			return error('${tool} denied by ${control}')
		}
	}
	return skill
}

struct Harness {
	root     string
	broker   Broker
	product  map[string]json2.Any
	graph    Graph
	registry map[string]json2.Any
	plans    map[string][]map[string]json2.Any
	security SecurityAgent
}

fn load_harness(root string, path string) !Harness {
	mut c := load_catalog(root)!
	graph, changed := c.prepare()!
	if changed { return error('Catalog changed. Run hashish sync before using the harness.') }
	file := if path == '' { local(root, 'harness.json')! } else { path }
	registry := read_object(file)!
	b := new_broker(c, registry)!
	mut plans := map[string][]map[string]json2.Any{}
	for name, definition in field(registry, 'workflows').as_map() {
		plans[name] = workflow_plan(b, name, definition)!
	}
	return Harness{root, b, c.product, graph, registry, plans, compile_security(b, plans)!}
}

// review_policy validates and fingerprints a candidate configuration without
// granting it authority, opening lifecycle memory, or connecting to a service.
pub fn review_policy(root string, path string) !json2.Any {
	h := load_harness(root, path)!
	b := h.broker
	return {
		'approvalDigest': json2.Any(b.pin)
		'registry':       json2.Any(h.registry)
		'securityPacks': json2.Any(b.packs)
		'rulesets': json2.Any(h.security.manifests)
		'inactiveRules': json2.Any(strings_any(h.security.inactive))
		'denied':         json2.Any(b.denied.keys().map(json2.Any({
			'tool':    json2.Any(it)
			'control': b.denied[it]
		})))
		'controls':       json2.Any(b.controls.nodes.map(node_value(it)))
	}
}

fn approved_harness(root string, path string, actor string, approval string, mcp bool) !Harness {
	h := load_harness(root, path)!
	if approval != h.broker.pin {
		return error('Unapproved policy or standards. Review HASHSTACK_POLICY_SHA256.')
	}
	if actor !in h.broker.agents { return error('Unknown HASHSTACK_AGENT') }
	if mcp && 'hashstack.harness' !in h.broker.mcps { return error('Harness MCP is not approved') }
	return h
}
