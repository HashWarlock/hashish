module memory

import hashish.internal.catalog { init_catalog, sync }
import hashish.internal.model { digest, field, str_field }
import hashish.internal.storage { local, object_from }
import json2
import os
import rand

fn lifecycle_request(root string, actor string, tool string, args string) !map[string]json2.Any {
	return memory_tool(root, 'shop', actor, tool, object_from(args, 'test')!)!.as_map()
}

fn reject_lifecycle(root string, tool string, args string) ! {
	parsed := object_from(args, 'test')!
	memory_tool(root, 'shop', 'reviewer', tool, parsed) or { return }
	assert false, 'Accepted ${tool} with ${args}'
}

fn test_case_projection_and_transition_guards() ! {
	root := os.join_path(os.temp_dir(), 'hs-cases-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	init_catalog(root, {
		'id': 'shop'
	})!
	before := os.read_file(local(root, 'product.json')!)!
	id := '{"id":"C-1"}'
	opening := '{"id":"C-1","description":"Which data to retain?","stage":"design","links":["product:shop"]}'
	decision := '{"id":"C-1","message":"Keep receipts","reason":"Audit","why":"Prevent duplicate refunds"}'
	reject_lifecycle(root, 'case.get', id)!
	assert memory_graph(root, 'shop')!.nodes.len == 0
	assert !os.exists(lifecycle_path(root)!)
	opened := lifecycle_request(root, 'team', 'case.open', opening)!
	assert str_field(opened, 'status') == 'open'
	reject_lifecycle(root, 'case.open', opening)!
	reject_lifecycle(root, 'case.close', id)!
	reject_lifecycle(root, 'case.decide', '{"id":"C-1","message":"Omit","reason":"Cost"}')!
	reject_lifecycle(root, 'case.message', '{"id":"C-1","message":"Hello","actor":"imposter"}')!
	lifecycle_request(root, 'support', 'case.message', '{"id":"C-1","message":"💡 receipts"}')!
	decided := lifecycle_request(root, 'reviewer', 'case.decide', decision)!
	assert str_field(decided, 'status') == 'decided'
	reject_lifecycle(root, 'case.decide', decision)!
	reply := lifecycle_request(root, 'team', 'case.message', '{"id":"C-1","message":"Shipped"}')!
	assert reply.len == 2 && str_field(reply, 'status') == 'decided'
	lifecycle_request(root, 'reviewer', 'case.close', id)!
	reject_lifecycle(root, 'case.message', '{"id":"C-1","message":"Edit"}')!
	reject_lifecycle(root, 'case.close', id)!
	reject_lifecycle(root, 'case.decide', decision)!
	// Rebuilding the disposable index cannot affect the lifecycle journal.
	os.rm(local(root, catalog.database)!)!
	sync(root)!
	assert os.read_file(local(root, 'product.json')!)! == before
	record := lifecycle_request(root, 'team', 'case.get', id)!
	assert str_field(record, 'decision') == 'Keep receipts'
	assert str_field(record, 'reason') == 'Audit'
	assert str_field(record, 'why') == 'Prevent duplicate refunds'
	assert str_field(record, 'status') == 'closed'
	assert str_field(record, 'description') == 'Which data to retain?'
	log := field(record, 'messageLog').as_array()
	assert log.map(str_field(it.as_map(), 'actor')) == ['team', 'support', 'reviewer', 'team',
		'reviewer']
	assert log.map(str_field(it.as_map(), 'event')) == ['case.open', 'case.message', 'case.decide',
		'case.message', 'case.close']
	assert log.all(str_field(it.as_map(), 'at').ends_with('Z'))
	assert str_field(log[1].as_map(), 'message') == '💡 receipts'
	assert digest(memory_graph(root, 'shop')!.nodes[0].data) == digest(record)
	assert memory_graph(root, 'other')!.nodes.len == 0
	if _ := memory_tool(root, 'other', 'team', 'case.get', object_from(id, 'test')!) {
		assert false, 'Read a case from another product'
	}
}

fn test_observations_link_lifecycle_stages_and_are_append_only() ! {
	root := os.join_path(os.temp_dir(), 'hs-life-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	lifecycle_request(root, 'ops', 'case.open', '{"id":"C","stage":"planning","description":"Cutover"}')!
	observation := '{"id":"O.1","stage":"operations","description":"Traffic moved","evidence":"metric 100%","links":["case:C","data:Orders"]}'
	receipt := lifecycle_request(root, 'ops', 'memory.record', observation)!
	assert receipt.len == 1 && str_field(receipt, 'id') == 'O.1'
	g := memory_graph(root, 'shop')!
	assert g.nodes.map(it.id) == ['case:C', 'memory:O.1']
	assert g.edges.filter(it.relation == 'references' && it.from == 'memory:O.1').map(it.to) == [
		'case:C',
		'data:Orders',
	]
	assert g.edges.filter(it.from == 'product:shop').len == 2
	data := g.nodes[1].data.as_map()
	assert str_field(data, 'stage') == 'operations'
	assert str_field(data, 'actor') == 'ops'
	assert str_field(data, 'evidence') == 'metric 100%'
	assert str_field(data, 'at').ends_with('Z')
	reject_lifecycle(root, 'memory.record', observation)!
	assert memory_graph(root, 'shop')!.digest == g.digest
}

fn test_invalid_lifecycle_args_create_no_state() ! {
	root := os.join_path(os.temp_dir(), 'hs-invalid-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	for invalid in ['null', '3', '["data"]', '["data:"]', '["data:B","data:B"]', '[false]'] {
		reject_lifecycle(root, 'case.open', '{"id":"A","stage":"x","description":"y","links":${invalid}}')!
	}
	for invalid in ['{"id":"A","stage":"x","description":" "}', '{"id":"A","description":"d"}',
		'{"id":"A:B","stage":"x","description":"d"}',
		'{"id":"A","stage":"x","description":"d","status":"closed"}'] {
		reject_lifecycle(root, 'case.open', invalid)!
	}
	reject_lifecycle(root, 'memory.record', '{"id":"A","stage":"x","description":"d"}')!
	assert !os.exists(root)
}

fn competing_decision(root string, actor string) string {
	lifecycle_request(root, actor, 'case.decide',
		'{"id":"C","message":"${actor}","reason":"Budget","why":"Reduce cost"}') or {
		return err.msg()
	}
	return 'won'
}

fn test_concurrent_case_decisions_are_serialized() ! {
	root := os.join_path(os.temp_dir(), 'hs-race-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	lifecycle_request(root, 'team', 'case.open', '{"id":"C","stage":"design","description":"Choose"}')!
	a := spawn competing_decision(root, 'alice')
	b := spawn competing_decision(root, 'bob')
	results := [a.wait(), b.wait()]
	assert results.count(it == 'won') == 1
	assert results.count(it.contains('Only an open case')) == 1
	record := lifecycle_request(root, 'team', 'case.get', '{"id":"C"}')!
	log := field(record, 'messageLog').as_array()
	assert log.len == 2
	winner := if results[0] == 'won' { 'alice' } else { 'bob' }
	assert str_field(log[1].as_map(), 'actor') == winner
	assert str_field(record, 'decision') == winner
}

fn test_case_requires_a_complete_classification_when_provided() ! {
	root := os.join_path(os.temp_dir(), 'hs-classify-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	init_catalog(root, { 'id': 'shop' })!
	for suffix in ['"topic":"privacy"', '"intent":"limit-retention"',
		'"topic":"privacy","intent":"limit/retention"', '"topic":"Privacy","intent":"limit-retention"'] {
		reject_lifecycle(root, 'case.open',
			'{"id":"A1","description":"Choose a retention period","stage":"design",' + suffix + '}')!
	}
	assert !os.exists(lifecycle_path(root)!)
}
