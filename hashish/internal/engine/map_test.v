module engine

import hashish.internal.auth { Identity }
import hashish.internal.catalog { init_catalog }
import hashish.internal.model { encode, field, parse_json, pretty, str_field, string_list, strings_any }
import hashish.internal.storage { local, read_object, write_new }
import json2
import os
import rand

fn map_identity() !Identity {
	return Identity{'https://example.invalid', 'map-user'}
}

fn teammate_identity() !Identity {
	return Identity{'https://example.invalid', 'map-teammate'}
}

fn workflow_identity() !Identity {
	return Identity{'https://example.invalid', 'workflow-user'}
}

fn map_fixture(root string, product string) !Host {
	init_catalog(root, {
		'seed': os.join_path(@VMODROOT, 'examples', 'dispatch.seed.json')
		'id':   product
		'name': product.capitalize()
	})!
	mut policy := read_object(os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json'))!
	policy['productId'] = product
	mut agents := field(policy, 'agents').as_map().clone()
	agents['viewer'] = strings_any(['map_view'])
	policy['agents'] = agents
	user := map_identity()!.principal()!
	teammate := teammate_identity()!.principal()!
	workflow := workflow_identity()!.principal()!
	grants := json2.Any({
		'agents': json2.Any(strings_any(['mapper', 'curator', 'viewer', 'analyst']))
		'audit':  false
	})
	policy['principals'] = json2.Any({
		user:     grants
		teammate: grants
		workflow: json2.Any({
			'agents':       json2.Any(strings_any(['orchestrator']))
			'audit':        false
			'workflowOnly': true
		})
	})
	write_new(local(root, 'harness.json')!, pretty(policy))!
	h := load_harness(root, '')!
	return Host{ actor: 'mapper', approval: h.broker.pin, identify: map_identity }
}

fn map_read(session MapSession, filters string) !map[string]json2.Any {
	return session.handle({
		'tool': json2.Any('map.view')
		'args': parse_json(filters)!
	})!.as_map()
}

fn map_denied(session MapSession, raw string) ! {
	req := parse_json(raw)!.as_map()
	if _ := session.handle(req) {
		assert false, 'Unexpectedly accepted ' + raw
	}
}

fn open_map_case(session MapSession, product string) ! {
	session.handle({
		'tool':    json2.Any('case.open')
		'product': product
		'args':    parse_json('{"id":"delivery-31","stage":"operations","topic":"ownership","intent":"route-exceptions","description":"Verify queue owner"}')!
	})!
}

fn test_portfolio_routes_same_case_id_under_separate_product_permissions() ! {
	base := os.join_path(os.temp_dir(), 'hs-portfolio-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	first := os.join_path(base, 'dispatch')
	second := os.join_path(base, 'returns')
	host := map_fixture(first, 'dispatch')!
	other := map_fixture(second, 'returns')!
	path := os.join_path(base, 'portfolio.json')
	entry := json2.Any({
		'root':           json2.Any(second)
		'agent':          'curator'
		'approvalDigest': other.approval
	})
	write_new(path, pretty({
		'products': json2.Any([entry])
	}))!
	session := map_session(first, host, path)!
	assert session.sources.len == 2
	user := map_identity()!.principal()!
	assert session.sources.all(it.host.user == user)
	for product in ['dispatch', 'returns'] {
		open_map_case(session, product)!
	}
	decision := '{"tool":"case.decide","product":"dispatch","args":{"id":"delivery-31","message":"Reroute","reason":"Owner changed","why":"Reduce delays"}}'
	map_denied(session, decision)!
	session.handle(parse_json(decision.replace('dispatch', 'returns'))!.as_map())!
	view := map_read(session, '{}')!
	products := view['products']!.as_array()
	assert products.map(str_field(it.as_map(), 'id')) == ['dispatch', 'returns']
	assert 'case.decide' !in string_list(products[0].as_map(), 'permissions')
	assert 'case.decide' in string_list(products[1].as_map(), 'permissions')
	index := view['index']!.as_map()
	items := index['items']!.as_array()
	assert items.len == 2 && items.all(str_field(it.as_map(), 'id') == 'delivery-31')
	assert str_field(items[0].as_map(), 'path') != str_field(items[1].as_map(), 'path')
	for product, status in {
		'dispatch': 'open'
		'returns':  'decided'
	} {
		filtered := map_read(session, '{"product":"${product}"}')!['index']!.as_map()
		assert filtered['total']!.int() == 2 && filtered['matched']!.int() == 1
		assert str_field(filtered, 'root') == str_field(index, 'root')
		item := filtered['items']!.as_array()[0].as_map()
		assert str_field(item, 'product') == product && str_field(item, 'status') == status
	}
	// An approved root cannot be added twice, even with a second actor.
	if _ := map_session(second, other, path) {
		assert false, 'Duplicate portfolio product'
	} else {
		assert err.msg().contains('Duplicate')
	}
}

fn test_map_access_filters_cases_and_rejects_untrusted_fields() ! {
	root := os.join_path(os.temp_dir(), 'hs-map-access-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	host := map_fixture(root, 'dispatch')!
	workflow := Host{ ...host, actor: 'orchestrator', identify: workflow_identity }
	for rejected in [workflow, Host{ ...host, actor: 'analyst' }] {
		if _ := map_session(root, rejected, '') {
			assert false, 'Map opened without direct map.view'
		} else {
			assert err.msg().contains('Direct map access required')
		}
	}
	session := map_session(root, host, '')!
	open_map_case(session, 'dispatch')!
	viewer := map_session(root, Host{ ...host, actor: 'viewer' }, '')!
	view := map_read(viewer, '{}')!
	assert view['index']!.as_map()['total']!.int() == 0
	assert !encode(view).contains('delivery-31')
	assert string_list(view['products']!.as_array()[0].as_map(), 'permissions') == ['map.view']
	map_denied(viewer, '{"tool":"case.message","product":"dispatch","args":{"id":"delivery-31","message":"Unauthorized"}}')!
	for raw in [
		'{"tool":"map.view","args":{},"actor":"curator"}',
		'{"tool":"map.view","args":{"root":"/"}}',
		'{"tool":"map.view","args":[]}',
		'{"tool":"case.get","product":"dispatch","args":{"id":"delivery-31"}}',
		'{"tool":"case.message","product":"other","args":{"id":"delivery-31","message":"Wrong product"}}',
		'{"tool":"case.message","product":"dispatch","user":"other","args":{"id":"delivery-31","message":"Impersonate"}}',
		'{"tool":"case.message","product":"dispatch","args":{"id":"delivery-31","actor":"master","message":"Impersonate"}}',
	] {
		map_denied(session, raw)!
	}
	// The replacement user has the same grants. A new session is still required.
	source := session.sources[0]
	changed := MapSession{[MapSource{ ...source, host: Host{ ...source.host, identify: teammate_identity } }]}
	map_denied(changed, '{"tool":"map.view","args":{}}')!
	map_denied(changed, '{"tool":"case.message","product":"dispatch","args":{"id":"delivery-31","message":"Changed session"}}')!
	after := map_read(session, '{}')!
	assert after['index']!.as_map()['total']!.int() == 1
	for text in ['Unauthorized', 'Wrong product', 'Impersonate', 'Changed session'] {
		assert !encode(after).contains(text)
	}
}

fn test_map_comments_need_a_second_principal_before_becoming_context() ! {
	root := os.join_path(os.temp_dir(), 'hs-map-team-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	host := map_fixture(root, 'dispatch')!
	author := map_session(root, host, '')!
	before := map_read(author, '{}')!
	product := before['products']!.as_array()[0].as_map()
	target := product['nodes']!.as_array().filter(str_field(it.as_map(), 'id') == 'product:dispatch')[0].as_map()
	message := 'Carrier events arrive every two hours'
	posted := author.handle({
		'tool':    json2.Any('map.comment')
		'product': 'dispatch'
		'args':    json2.Any({
			'target':  field(target, 'id')
			'hash':    field(target, 'hash')
			'message': message
		})
	})!.as_map()
	assert str_field(posted, 'status') == 'pending'
	id := str_field(posted, 'id')
	get := '{"tool":"context.get","product":"dispatch","args":{"id":"comment:${id}"}}'
	review := '{"tool":"map.review","product":"dispatch","args":{"id":"${id}","verdict":"accept"}}'
	map_denied(author, get)!
	map_denied(author, review)!
	curator := Host{ ...host, actor: 'curator' }
	map_denied(map_session(root, curator, '')!, review)!
	teammate := map_session(root, Host{ ...curator, identify: teammate_identity }, '')!
	pending := map_read(teammate, '{}')!['products']!.as_array()[0].as_map()['comments']!.as_array()
	assert pending.len == 1 && str_field(pending[0].as_map(), 'message') == message
	verdict := teammate.handle(parse_json(review)!.as_map())!
	assert str_field(verdict.as_map(), 'status') == 'accepted'
	page := author.handle(parse_json(get)!.as_map())!.as_map()
	assert str_field(page, 'trust') == 'untrusted'
	data := parse_json(str_field(page, 'chunk'))!.as_map()
	assert str_field(data, 'message') == message
	assert 'actor' !in data && 'reviewer' !in data
	after := map_read(author, '{}')!
	assert after['index']! == before['index']!
	assert str_field(after['products']!.as_array()[0].as_map(), 'discussionDigest') != str_field(product, 'discussionDigest')
}
