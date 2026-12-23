module engine

import hashish.internal.broker { Broker, new_broker }
import hashish.internal.catalog { load_catalog }
import hashish.internal.contracts
import hashish.internal.guidance
import hashish.internal.model { Graph, node_value, registry_entries, strings_any }
import hashish.internal.security { SecurityAgent, compile_security }
import hashish.internal.storage { local, read_policy_object }
import hashish.internal.workflow { Plan, workflow_plan }
import json2

struct Harness {
	root     string
	broker   Broker
	product  map[string]json2.Any
	graph    Graph
	registry map[string]json2.Any
	plans    map[string]Plan
	security SecurityAgent
}

fn load_harness(root string, path string) !Harness {
	mut c := load_catalog(root)!
	graph, changed, _ := c.prepare()!
	if changed { return error('Catalog changed. Run hashish sync before using the harness.') }
	file := if path == '' { local(root, 'harness.json')! } else { path }
	registry := read_policy_object(file)!
	b := new_broker(c, registry)!
	mut plans := map[string]Plan{}
	mut nodes := map[string][]map[string]json2.Any{}
	for name, definition in registry_entries(registry, 'workflows') {
		plans[name] = workflow_plan(b, name, definition)!
		nodes[name] = plans[name].nodes
	}
	return Harness{root, b, c.product, graph, registry, plans, compile_security(b.product_id, b.security_agent, b.packs, nodes)!}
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
		'guidanceCatalog': json2.Any(guidance.catalog_digest())
		'rulesets': json2.Any(h.reviews()!)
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
	approved := approval == h.broker.pin
	registered := actor in h.broker.agents
	if !contracts.broker_admission(approved, registered, mcp, 'hashstack.harness' in h.broker.mcps) {
		if !approved { return error('Unapproved policy or standards. Review HASHSTACK_POLICY_SHA256.') }
		if !registered { return error('Unknown HASHSTACK_AGENT') }
		return error('Harness MCP is not approved')
	}
	return h
}
