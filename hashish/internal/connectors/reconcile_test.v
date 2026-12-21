module connectors

import hashish.internal.model { encode, parse_json, str_field }
import hashish.internal.schema { CatalogSchema }
import hashish.internal.storage { read_object }
import json2
import os

fn dispatch_product() !map[string]json2.Any {
	return read_object(os.join_path(@VMODROOT, 'examples', 'dispatch', 'product.json'))!
}

fn sample_record(fields string) !json2.Any {
	return parse_json('{"productId":"dispatch","system":"CRM","recordId":"1","outcome":"Fewer lost parcels","fields":${fields}}')!
}

fn test_source_schema_allows_empty_observed_strings_only() ! {
	mut issues := []string{}
	definition := source_schema()
	CatalogSchema{}.verify(definition, sample_record('{"identity.name":""}')!, 'record', mut issues)!
	assert issues.len == 0
	CatalogSchema{}.verify(definition, sample_record('{"identity.name":false}')!, 'record', mut issues)!
	assert issues.len == 1
}

fn test_reconcile_uses_catalog_ownership_and_retains_matching_evidence() ! {
	product := dispatch_product()!
	first := sample_record('{"people.supportTeam.id":"untrusted","identity.name":"Dispatch","stack":"node-http"}')!
	second := parse_json('{"recordId":"2","system":"CRM","productId":"dispatch",
		"outcome":"Fewer lost parcels","fields":{"classification.vendor":"A Ltd",
		"dataObjects.0.retention":"  ","apis.consumes.0.protocol":"HTTPS"}}')!
	delta, updates := reconcile(product, [first, second])!
	assert delta.nodes.filter(it.kind == 'source').len == 2
	assert delta.nodes.filter(it.kind == 'outcome').len == 1
	assert delta.nodes.filter(it.kind == 'update').len == 3
	assert delta.edges.filter(it.relation == 'assignedTo').map(it.to).sorted() == [
		'person:productOwner',
		'person:supportTeam',
		'person:technicalOwner',
	]
	assert delta.edges.filter(it.relation == 'informs').len == 2
	assert updates.len == 3
	mut findings := map[string]string{}
	for update in updates {
		item := update.as_map()
		assert item.len == 10
		assert str_field(item, 'id').starts_with('sha256:')
		assert str_field(item, 'productId') == 'dispatch'
		findings[str_field(item, 'field')] = [str_field(item, 'stakeholder'), str_field(item, 'issue'),
			str_field(item, 'expected'), str_field(item, 'observed')].join('|')
	}
	assert findings['people.supportTeam.id'] == 'demo-ops|mismatch|demo-ops|untrusted'
	assert findings['classification.vendor'] == 'demo-alex|missing_catalog||A Ltd'
	assert findings['dataObjects.0.retention'] == 'demo-sam|missing_source|30 days|  '
	reordered := sample_record('{"identity.name":"Dispatch","stack":"node-http","people.supportTeam.id":"untrusted"}')!
	repeat, again := reconcile(product, [second, reordered])!
	assert repeat.digest == delta.digest
	assert encode(again) == encode(updates)
}

fn test_reconcile_stable_ids_and_freshness() ! {
	product := dispatch_product()!
	one := sample_record('{"identity.name":"Package"}')!
	two := sample_record('{"identity.name":"Parcel"}')!
	before, a := reconcile(product, [one])!
	after, b := reconcile(product, [two])!
	assert before.digest != after.digest
	assert str_field(a[0].as_map(), 'id') == str_field(b[0].as_map(), 'id')
	resolved, clean := reconcile(product, [sample_record('{"identity.name":"Dispatch"}')!])!
	assert clean.len == 0
	assert resolved.nodes.len == 2
	empty, none_pending := reconcile(product, [])!
	assert empty.nodes.len == 0
	assert none_pending.len == 0
	assert resolved.digest != empty.digest
}

fn reject_reconcile(product map[string]json2.Any, records []json2.Any) {
	reconcile(product, records) or { return }
	assert false, 'Expected reconciliation to fail'
}

fn test_reconcile_errors_reject_the_entire_batch() ! {
	product := dispatch_product()!
	row := sample_record('{"identity.name":"Sample"}')!
	reject_reconcile(product, [row, row])
	reject_reconcile(product, [row, json2.Any(json2.null)])
	reject_reconcile(product, [row, parse_json(encode(row).replace('dispatch', 'another'))!])
	reject_reconcile(product, [parse_json(encode(row).replace('"CRM"', '" "'))!])
	reject_reconcile(product, [parse_json(encode(row).replace('"CRM"', '"CRM","to":"me"'))!])
	for fields in ['{}', '[]', 'null', '{"identity.name":42}', '{"identity.name":null}',
		'{"identity.name":[]}', '{"quality.warnings.0":"secret"}', '{"meta.digest":"derived"}',
		'{"decisions.count":"2"}', '{"identity":"object"}', '{"unknown":"field"}', '{"stack.0":"field"}',
		'{"technology.*.name":"bad"}', '{"dataObjects.00.name":"bad"}', '{"technology.3.name":"bad"}',
		'{"identity.name":"${'x'.repeat(8193)}"}'] {
		reject_reconcile(product, [sample_record(fields)!])
	}
	reject_reconcile(product, []json2.Any{len: 101, init: row})
}

fn test_reconcile_never_invents_an_owner() ! {
	mut product := dispatch_product()!
	product['people'] = map[string]json2.Any{}
	product['approver'] = map[string]json2.Any{}
	graph, updates := reconcile(product, [sample_record('{"people.technicalOwner.id":"Alice"}')!])!
	assert str_field(updates[0].as_map(), 'stakeholder') == 'unassigned'
	assert graph.edges.all(it.relation != 'assignedTo')
}
