module inventory

import hashish.internal.model { digest, encode, field, parse_json, str_field, string_list }
import json2
import math

const sample = '{"id":"Orders","stack":"Node",
	"api":{"type":"OpenAPI","contract":"contracts/Order-v1.yaml","operations":[" POST /orders ","GET /orders/{id}"]},
	"gateway":{"type":"Kong","public":true,"tls":false},
	"backend":{"type":"HTTP","store":"MongoDB"},
	"security":{"auth":"OAuth2","critical":2},
	"quality":{"coverage":85,"tests":143,"failed":3,"latencyMs":275}}'

fn source(rows []string) !json2.Any {
	return parse_json('{"version":1,"services":[' + rows.join(',') + ']}')!
}

fn entries(value json2.Any) []json2.Any {
	return field(value.as_map(), 'services').as_array()
}

fn test_exact_portable_inventory_digest_and_risk_preservation() ! {
	input := source([sample])!
	prior := encode(input)
	report := normalize(input)!
	assert prior == encode(input)
	assert validate(report)! == report
	assert validate(parse_json(encode(report))!)! == report
	row := entries(report)[0].as_map()
	assert str_field(row, 'id') == 'orders'
	assert str_field(row, 'stack') == 'node'
	api := field(row, 'api').as_map()
	assert str_field(api, 'protocol') == 'http'
	assert str_field(api, 'contract') == 'contracts/Order-v1.yaml'
	assert string_list(api, 'operations') == ['GET /orders/{id}', 'POST /orders']
	assert field(field(row, 'gateway').as_map(), 'public').bool()
	assert !field(field(row, 'gateway').as_map(), 'tls').bool()
	assert field(field(row, 'quality').as_map(), 'failed').int() == 3
	assert field(field(row, 'security').as_map(), 'critical').int() == 2
	// Independently computed with Node crypto over recursively sorted
	// object keys, compact UTF-8 JSON, and the outer digest field omitted.
	assert str_field(row, 'digest') == 'sha256:759f82bdd5292ecf46c97c51aa05140dfd0ccf42fb567d994cb76b5fc52eae91'
	assert str_field(report.as_map(), 'digest') == 'sha256:567037d303271b295fe00970de14dbcebdd99164554990f06b3d29ff68ed3c74'
}

fn test_heterogeneous_metadata_maps_and_order_are_stable() ! {
	kinds := ['OpenAPI', 'REST', 'GraphQL', 'gRPC', 'AsyncAPI', 'Event', 'SOAP', 'WebSocket']
	wires := ['http', 'http', 'graphql', 'grpc', 'event', 'event', 'soap', 'websocket']
	gateways := ['Kong', 'envoy', 'aws-api-gateway', 'azure-apim', 'nginx', 'istio', 'none',
		'internal-v3']
	families := ['api-gateway', 'reverse-proxy', 'managed', 'managed', 'reverse-proxy', 'service-mesh',
		'none', 'other']
	stacks := ['node', 'Java', 'dotnet', 'Go', 'v', 'python', 'Rust', 'legacy-4']
	auth := ['oauth2', 'OIDC', 'mtls', 'api-key', 'none']
	mut different := []string{}
	for i, kind in kinds {
		different << sample.replace_each(['Orders', 'service-${i}', 'Node', stacks[i], 'OpenAPI',
			kind, 'Kong', gateways[i], 'OAuth2', auth[i % auth.len]])
	}
	report := normalize(source(different.reverse())!)!
	assert validate(report)! == report
	mut reordered := []string{}
	for row in different {
		reordered << row.replace('" POST /orders ","GET /orders/{id}"', '"GET /orders/{id}","POST /orders"')
	}
	assert normalize(source(reordered)!)! == report
	for i, value in entries(report) {
		item := value.as_map()
		assert str_field(item, 'id') == 'service-${i}'
		assert str_field(item, 'stack') == stacks[i].to_lower_ascii()
		api := field(item, 'api').as_map()
		assert str_field(api, 'type') == kinds[i].to_lower_ascii()
		assert str_field(api, 'protocol') == wires[i]
		gateway := field(item, 'gateway').as_map()
		assert str_field(gateway, 'family') == families[i]
		assert str_field(gateway, 'type') == gateways[i].to_lower_ascii()
	}
}

fn expect_bad(input json2.Any, hint string) {
	normalize(input) or {
		assert err.msg().contains(hint)
		assert !err.msg().contains('fixture-secret')
		return
	}
	assert false, 'Unexpectedly accepted invalid source for ${hint}'
}

fn test_reject_unknown_or_missing_fields_bad_types_and_duplicates() ! {
	expect_bad(json2.Any(json2.null), 'inventory')
	expect_bad(parse_json('{"version":1,"services":[],"spare":true}')!, 'unexpected')
	expect_bad(parse_json('{"version":"1","services":[]}')!, 'version')
	expect_bad(parse_json('{"version":2,"services":[]}')!, 'version')
	expect_bad(source([])!, 'services')
	expect_bad(source([sample, sample.replace('Orders', 'orders')])!, 'duplicates')
	expect_bad(source([sample.replace(' POST /orders ', ' GET /orders/{id} ')])!, 'duplicates')
	for edit in [
		['"stack":"Node",', '', 'stack'],
		['"id":', '"untrusted":1,"id":', 'unexpected'],
		['"gateway":', '"gateway":null,"ignored":', 'unexpected'],
		['"api":', '"api":false,"foo":', 'unexpected'],
		['"type":"OpenAPI"', '"type":"OpenAPI","protocol":"http"', 'unexpected'],
		['"type":"Kong"', '"type":"Kong","family":"none"', 'unexpected'],
		['"coverage":85', '"coverage":101', 'coverage'],
		['"critical":2', '"critical":-1', 'critical'],
		['"failed":3', '"failed":144', 'failed'],
		['"latencyMs":275', '"latencyMs":2.75', 'latencyMs'],
		['"tests":143', '"tests":2147483648', 'tests'],
		['"public":true', '"public":1', 'public'],
		['"tls":false', '"tls":"false"', 'tls'],
		['"store":"MongoDB"', '"store":null', 'store'],
		['"Node"', '"node--18"', 'stack'],
		['"OpenAPI"', '"unknown"', 'api.type'],
		['"OAuth2"', '"basic"', 'security.auth'],
		['" POST /orders "', 'false', 'operations'],
		['" POST /orders "', '"   "', 'operations'],
		['" POST /orders "', '"password=fixture-secret"', 'credentials'],
	] {
		expect_bad(source([sample.replace(edit[0], edit[1])])!, edit[2])
	}
}

fn test_relative_contract_and_operation_boundaries() ! {
	for invalid in ['../outside', '/absolute', 'schema/../other', 'sub//file', 'contract/.',
		'file://name', 'contracts/.key', 'C:\\path', 'a#b', 'file?query', 'x'.repeat(257)] {
		if _ := contract_path(json2.Any(invalid), 'path') {
			assert false
		}
	}
	assert contract_path(json2.Any('proto/v1/tasks.proto'), 'path')! == 'proto/v1/tasks.proto'
	assert operation_name(json2.Any('  查询 É 📦  '), 'op')! == '查询 É 📦'
	assert operation_name(json2.Any('é'.repeat(128)), 'op')!.len == 256
	for invalid in ['\u00a0', 'a\u2028b', 'bad\x00', 'bad\n', 'a'.repeat(257), [u8(0xff)].bytestr()] {
		if _ := operation_name(json2.Any(invalid), 'op') {
			assert false
		}
	}
	for invalid in [json2.Any(math.inf(1)), math.nan(), 1.5, true, -1, '1', u64(1) << 63] {
		if _ := number(invalid, 'count', count_limit) {
			assert false
		}
	}
	assert number(json2.Any(2147483647), 'count', count_limit)! == 2147483647
	assert number(json2.Any(0), 'count', 0)! == 0
}

fn expect_tampered(report json2.Any, hint string) {
	validate(report) or {
		assert err.msg().contains(hint)
		return
	}
	assert false, 'Unexpectedly accepted an altered inventory'
}

fn test_validate_recomputes_nested_and_top_level_facts_and_canonical_order() ! {
	report := normalize(source([sample, sample.replace('Orders', 'z')])!)!
	raw := encode(report)
	for change in [
		['"orders"', '"Orders"', 'canonical'],
		['"protocol":"http"', '"protocol":"grpc"', 'protocol'],
		['"family":"api-gateway"', '"family":"none"', 'family'],
		['"failed":3', '"failed":0', 'digest'],
		['"GET /orders/{id}","POST /orders"', '"POST /orders","GET /orders/{id}"', 'canonical'],
		['"coverage":85', '"coverage":85,"extra":1', 'unexpected'],
		['"schema":', '"extra":1,"schema":', 'unexpected'],
		['hashish.system-inventory/v1', 'hashish.system-inventory/v2', 'schema'],
	] {
		expect_tampered(parse_json(raw.replace(change[0], change[1]))!, change[2])
	}
	mut altered := report.as_map().clone()
	altered['digest'] = digest(json2.Any('wrong'))
	expect_tampered(altered, 'digest')
	altered['services'] = entries(report).reverse()
	expect_tampered(altered, 'sorted')
	// Recompute both hashes after supplying a false derived protocol.
	mut item := entries(report)[0].as_map().clone()
	mut api := field(item, 'api').as_map().clone()
	api['protocol'] = 'grpc'
	item['api'] = api
	item.delete('digest')
	item['digest'] = digest(item)
	altered['services'] = [json2.Any(item)]
	altered.delete('digest')
	altered['digest'] = digest(altered)
	expect_tampered(altered, 'protocol')
}

fn test_service_operation_and_encoded_report_limits() ! {
	base := parse_json(sample)!.as_map()
	mut rows := []json2.Any{}
	for i in 0 .. 256 {
		mut item := base.clone()
		item['id'] = 'service-${i}'
		rows << json2.Any(item)
	}
	report := normalize({
		'version':  json2.Any(1)
		'services': rows
	})!
	assert entries(report).len == 256
	rows << rows[0]
	expect_bad({
		'version':  json2.Any(1)
		'services': rows
	}, 'services')
	mut large := []json2.Any{}
	for i in 0 .. 256 {
		large << json2.Any('x'.repeat(253) + i.str())
	}
	mut api := field(base, 'api').as_map().clone()
	api['operations'] = large.clone()
	mut many := parse_json(sample)!.as_map().clone()
	many['api'] = api
	assert collection(field(api, 'operations'), 'operations')!.len == 256
	large << json2.Any('extra')
	if _ := collection(large, 'operations') {
		assert false
	}
	mut oversized := []json2.Any{}
	for i in 0 .. 65 {
		mut service_row := many.clone()
		service_row['id'] = 's-${i}'
		oversized << json2.Any(service_row)
	}
	expect_bad({
		'version':  json2.Any(1)
		'services': oversized
	}, '4 MiB')
}
