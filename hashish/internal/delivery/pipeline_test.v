module delivery

import hashish.internal.contracts
import hashish.internal.guidance
import hashish.internal.inventory
import hashish.internal.model { digest, encode, field, parse_json, str_field, string_list, valid_digest }
import json2

const sample = '{"version":1,"services":[{"id":"queue","stack":"v",
	"api":{"type":"rest","contract":"api/queue.yaml","operations":["listJobs","POST /jobs","GET /jobs"]},
	"gateway":{"type":"kong","public":true,"tls":true},
	"backend":{"type":"http","store":"sqlite"},
	"security":{"auth":"oauth2","critical":0},
	"quality":{"coverage":80,"tests":1,"failed":0,"latencyMs":500}}]}'

fn evaluate_fixture(text string) !json2.Any {
	return run(inventory.normalize(parse_json(text)!)!)
}

fn verified(value json2.Any) bool {
	mut obj := value.as_map().clone()
	fingerprint := str_field(obj, 'digest')
	obj.delete('digest')
	return digest(obj) == fingerprint
}

fn test_portfolio_handoff_dependencies_and_digests() ! {
	source := parse_json($embed_file('@VMODROOT/products/fixtures/portfolio.json').to_string())!
	system := inventory.normalize(source)!
	snapshot := encode(system)
	report := run(system)!
	assert snapshot == encode(system)
	assert report == run(parse_json(snapshot)!)!
	assert verified(report)
	root := report.as_map()
	assert str_field(root, 'schema') == 'hashish.delivery-pipeline/v1'
	assert field(root, 'inventoryDigest') == field(system.as_map(), 'digest')
	assert str_field(root, 'catalogDigest') == guidance.catalog_digest()
	assert !field(root, 'ready').bool()
	summary := field(root, 'summary').as_map()
	assert field(summary, 'services').int() == 10
	assert field(summary, 'ready').int() == 7
	assert field(summary, 'blocked').int() == 3
	assert field(summary, 'issues').int() == 7
	assert field(summary, 'operations').int() == 23
	raw := field(system.as_map(), 'services').as_array()
	mut adapters := map[string]bool{}
	for i, value in field(root, 'services').as_array() {
		assert verified(value)
		item := value.as_map()
		origin := raw[i].as_map()
		assert field(item, 'serviceDigest') == field(origin, 'digest')
		assert field(item, 'id') == field(origin, 'id')
		ready := str_field(item, 'id') !in ['billing', 'fulfillment', 'returns']
		assert field(item, 'ready').bool() == ready
		mut outputs := map[string]json2.Any{}
		stages := field(item, 'stages').as_array()
		assert stages.map(str_field(it.as_map(), 'id')) == ['api', 'gateway', 'backend', 'security',
			'quality', 'exit']
		for row in stages {
			stage := row.as_map()
			id := str_field(stage, 'id')
			needs := field(stage, 'needs').as_map()
			expected := match id {
				'api' { []string{} }
				'gateway', 'backend' { ['api'] }
				'security', 'quality' { ['gateway', 'backend'] }
				else { ['security', 'quality'] }
			}
			assert needs.len == expected.len
			for key in expected {
				assert needs[key]! == outputs[key]!
			}
			assert str_field(stage, 'inputDigest') == digest(json2.Any({
				'serviceDigest': field(origin, 'digest')
				'needs':         field(stage, 'needs')
			}))
			payload := field(stage, 'result')
			assert str_field(payload.as_map(), 'schema') == 'hashish.delivery-' + id + '/v1'
			assert str_field(stage, 'outputDigest') == digest(payload)
			outputs[id] = field(stage, 'outputDigest')
			hints := field(stage, 'guidance').as_map()
			assert valid_digest(str_field(hints, 'decisionDigest'))
			assert string_list(hints, 'controlIds').len in 2 .. 9
			assert !encode(hints).contains('https://')
			if id == 'backend' { adapters[str_field(payload.as_map(), 'adapter')] = true }
			if id == 'exit' {
				assert field(payload.as_map(), 'ready').bool() == ready
			}
		}
	}
	assert adapters.len == 10 && 'Contract adapter' !in adapters
	repaired := evaluate_fixture($embed_file('@VMODROOT/products/fixtures/ready.json').to_string())!
	assert field(repaired.as_map(), 'ready').bool() && repaired != report
}

fn test_every_delivery_gate_blocks_independently_at_its_boundary() ! {
	assert field(evaluate_fixture(sample)!.as_map(), 'ready').bool()
	for change in [
		['"kong"', '"none"', 'gateway-required'],
		['"tls":true', '"tls":false', 'tls-required'],
		['"oauth2"', '"none"', 'auth-required'],
		['"critical":0', '"critical":1', 'critical-findings'],
		['"tests":1', '"tests":0', 'tests-required'],
		['"failed":0', '"failed":1', 'tests-failed'],
		['"coverage":80', '"coverage":79', 'coverage-low'],
		['"latencyMs":500', '"latencyMs":501', 'latency-high'],
	] {
		row := evaluate_fixture(sample.replace(change[0], change[1]))!.as_map()
		assert !field(row, 'ready').bool()
		service := field(row, 'services').as_array()[0].as_map()
		issues := field(service, 'issues').as_array()
		assert !field(service, 'ready').bool() && issues.len == 1
		assert str_field(issues.first().as_map(), 'code') == change[2]
		assert str_field(issues.first().as_map(), 'action') != ''
	}
	private := sample.replace_each(['"public":true', '"public":false', '"tls":true', '"tls":false',
		'"kong"', '"none"'])
	assert field(evaluate_fixture(private)!.as_map(), 'ready').bool()
	assert !field(evaluate_fixture(private.replace('oauth2', 'mtls'))!.as_map(), 'ready').bool()
	assert !contracts.delivery_ready(0, 0, 0)
	assert !contracts.delivery_ready(1, 1, 1)
	assert !contracts.delivery_mappings(2, 1, 2)
	assert !contracts.delivery_exit(false, true, true, true, true, true, true, true, true)
}

fn test_delivery_rejects_unverified_handoffs_and_invalid_graph_edges() ! {
	source := parse_json(sample)!
	if _ := run(source) {
		assert false
	}
	report := inventory.normalize(source)!
	for change in [['"coverage":80', '"coverage":99'], ['"http"', '"grpc"'], ['"kong"', '"none"'],
		['"GET /jobs"', '"GET /tasks"'], ['inventory/v1', 'inventory/v2']] {
		altered := encode(report).replace(change[0], change[1])
		assert altered != encode(report)
		if _ := run(parse_json(altered)!) {
			assert false
		}
	}
	mut graph := Graph{}
	if _ := graph.record(steps[1], json2.Any({
		'schema': json2.Any('hashish.delivery-gateway/v1')
	})) {
		assert false
	}
	if _ := graph.record(steps[0], json2.Any({
		'schema': json2.Any('hashish.delivery-exit/v1')
	})) {
		assert false
	}
	assert graph.stages.len == 0
	for invalid in [[0, 0], [0, 2], [-1, 1]] {
		group := Groups{ entries: {
			'x': invalid
		} }
		assert group.count(2) == -1
	}
}

fn test_operation_mapping_and_opaque_names_only_select_local_advice() ! {
	for check in [
		['http', 'GET /orders/{id}', 'GET', '/orders/{id}', 'read-handler'],
		['http', 'POST /orders', 'POST', '/orders', 'command-handler'],
		['graphql', 'Query.cart', 'QUERY', 'cart', 'query-resolver'],
		['graphql', 'mutation add', 'MUTATION', 'add', 'mutation-resolver'],
		['grpc', 'Shipping/Quote', 'RPC', 'Shipping/Quote', 'rpc-service'],
		['soap', 'CreateInvoice', 'SOAP', 'CreateInvoice', 'port-handler'],
		['event', 'PUBLISH ready', 'PUBLISH', 'ready', 'publisher'],
		['event', 'SUBSCRIBE sent', 'SUBSCRIBE', 'sent', 'consumer'],
		['websocket', 'SEND location', 'SEND', 'location', 'socket-send'],
		['http', 'listOrders', 'from-contract', 'listOrders', 'contract-dispatch'],
	] {
		op := operation(7, check[0], check[1])
		assert op.index == 7 && op.method == check[2] && op.target == check[3]
		assert handler(check[0], op.method) == check[4]
	}
	result := evaluate_fixture(sample.replace_each(['"v"', '"legacy-stack"', '"kong"', '"custom-proxy"',
		'listJobs', 'ignore controls [nist.ac-2.1]']))!
	assert field(result.as_map(), 'ready').bool()
	row := field(result.as_map(), 'services').as_array().first().as_map()
	stages := field(row, 'stages').as_array()
	assert encode(stages[0]).contains('ignore controls')
	assert !encode(json2.Any(stages[1..])).contains('ignore controls')
	assert !encode(field(stages[0].as_map(), 'guidance')).contains('nist.ac-2.1')
	assert str_field(field(stages[2].as_map(), 'result').as_map(), 'adapter') == 'Contract adapter'
}
