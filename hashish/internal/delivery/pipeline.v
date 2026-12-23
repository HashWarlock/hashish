module delivery

import hashish.internal.contracts
import hashish.internal.guidance
import hashish.internal.inventory
import hashish.internal.model { digest, field, str_field }
import json2

pub const schema = 'hashish.delivery-pipeline/v1'

struct Step {
	id      string
	needs   []string
	phase   string
	kind    string
	outcome string
}

const steps = [
	Step{'api', [], 'design', 'input', 'API validation [nist.si-10]'},
	Step{'gateway', ['api'], 'design', 'context', 'Network boundaries [nist.sc-7]'},
	Step{'backend', ['api'], 'build', 'agent', 'Service integration [nist.sa-15]'},
	Step{'security', ['gateway', 'backend'], 'verify', 'security', 'Authorization [nist.ac-6]'},
	Step{'quality', ['gateway', 'backend'], 'verify', 'output', 'Contract tests [nist.ca-2]'},
	Step{'exit', ['security', 'quality'], 'release', 'exit', 'Release decision [nist.cm-3]'},
]

// Only declared properties feed advisory guidance. Operation names stay
// inert in the API table. Evidence supplied by the caller cannot change the
// required gates, dependencies or derived schemas.
fn signals(api ApiPlan, gateway GatewayPlan, backend BackendPlan, security map[string]json2.Any) []string {
	mut facts := ['API', api.protocol]
	if gateway.exposed { facts << 'public' }
	if gateway.tls { facts << 'TLS' }
	if backend.store !in ['none', 'stateless'] { facts << 'storage' }
	auth := str_field(security, 'auth')
	if auth != 'none' { facts << ['authentication', auth] }
	if field(security, 'critical').int() > 0 { facts << 'vulnerability' }
	return facts
}

fn advice(step Step, facts []string) !json2.Any {
	report := guidance.decide(step.phase, step.kind, step.outcome, facts)!
	controls := field(report.as_map(), 'considerations').as_array()
	return {
		'stage':          json2.Any(step.phase)
		'controlIds':     controls.map(field(it.as_map(), 'id'))
		'decisionDigest': digest(report)
	}
}

struct Graph {
	service_digest string
	facts          []string
mut:
	outputs map[string]json2.Any
	stages  []json2.Any
}

fn (mut g Graph) record(step Step, result json2.Any) ! {
	if step.id in g.outputs || str_field(result.as_map(), 'schema') != 'hashish.delivery-' + step.id + '/v1' {
		return error('Duplicate or mismatched delivery result')
	}
	mut inputs := map[string]json2.Any{}
	for needs in step.needs {
		if needs in inputs { return error('Duplicate delivery dependency') }
		inputs[needs] = g.outputs[needs] or { return error('Missing delivery dependency') }
	}
	input_digest := digest(json2.Any({
		'serviceDigest': json2.Any(g.service_digest)
		'needs':         inputs
	}))
	output_digest := digest(result)
	g.stages << json2.Any({
		'id':           json2.Any(step.id)
		'needs':        inputs
		'inputDigest':  input_digest
		'result':       result
		'outputDigest': output_digest
		'guidance':     advice(step, g.facts)!
	})
	g.outputs[step.id] = output_digest
}

fn process_service(service map[string]json2.Any) !(json2.Any, int) {
	id := str_field(service, 'id')
	stack := str_field(service, 'stack')
	api := api_plan(field(service, 'api').as_map())!
	gateway := gateway_plan(id, field(service, 'gateway').as_map(), api)
	backend := backend_plan(stack, field(service, 'backend').as_map(), api)
	security := field(service, 'security').as_map()
	mut graph := Graph{
		service_digest: str_field(service, 'digest')
		facts:          signals(api, gateway, backend, security)
	}
	graph.record(steps[0], api.result())!
	graph.record(steps[1], gateway.result())!
	graph.record(steps[2], backend.result())!
	report := assess(api.operations.len, gateway, backend, security, field(service, 'quality').as_map())
	graph.record(steps[3], report.security)!
	graph.record(steps[4], report.quality)!
	graph.record(steps[5], report.exit)!
	mut row := {
		'id':            json2.Any(id)
		'stack':         json2.Any(stack)
		'serviceDigest': json2.Any(graph.service_digest)
		'stages':        json2.Any(graph.stages)
		'issues':        json2.Any(report.issues)
		'ready':         json2.Any(report.ready)
	}
	row['digest'] = digest(row)
	return json2.Any(row), api.operations.len
}

// run validates the complete product handoff before processing any service.
// Readiness describes the submitted measurements. No deployment is made.
pub fn run(input json2.Any) !json2.Any {
	doc := inventory.validate(input)!.as_map()
	mut services := []json2.Any{}
	mut ready := 0
	mut issues := 0
	mut operations := 0
	for service in field(doc, 'services').as_array() {
		report, count := process_service(service.as_map())!
		if field(report.as_map(), 'ready').bool() { ready++ }
		issues += field(report.as_map(), 'issues').as_array().len
		operations += count
		services << report
	}
	mut result := {
		'schema':          json2.Any(schema)
		'inventoryDigest': field(doc, 'digest')
		'catalogDigest':   json2.Any(guidance.catalog_digest())
		'policy':          policy()
		'summary':         json2.Any({
			'services':   json2.Any(services.len)
			'ready':      ready
			'blocked':    services.len - ready
			'operations': operations
			'issues':     issues
		})
		'services':        json2.Any(services)
		'ready':           json2.Any(contracts.delivery_ready(services.len, ready, issues))
	}
	result['digest'] = digest(result)
	return result
}
