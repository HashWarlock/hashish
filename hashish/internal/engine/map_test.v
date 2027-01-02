module engine

import hashish.internal.auth { Identity }
import hashish.internal.catalog { init_catalog }
import hashish.internal.chord
import hashish.internal.model { LayoutConflict, encode, field, parse_json, pretty, str_field, string_list, strings_any }
import hashish.internal.roomsearch
import hashish.internal.storage { local, read_object, set_owner_grant, write_new }
import hashish.internal.telemetry { audit_report }
import json2
import os
import rand
import time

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
	for i, actor in ['mapper', 'curator'] {
		agents := products[i].as_map()['capabilities']!.as_map()['agents']!.as_array()
		assert agents.len == 1 && str_field(agents[0].as_map(), 'name') == actor
		skills := agents[0].as_map()['skills']!.as_array()
		assert skills.any(str_field(it.as_map(), 'name') == 'decide') == (actor == 'curator')
	}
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

struct MapViewChecks {
mut:
	calls int
	switch_at int
	reject_at int
}

fn test_map_view_checks_identity_at_both_ends_of_each_refresh() ! {
	base := os.join_path(os.temp_dir(), 'hs-map-refresh-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	mut checks := &MapViewChecks{}
	identify := fn [mut checks] () !Identity {
		checks.calls++
		if checks.calls == checks.switch_at { return teammate_identity()! }
		if checks.calls == checks.reject_at { return error('Sign-in expired') }
		return map_identity()!
	}
	mut sources := []MapSource{}
	for id in ['dispatch', 'returns', 'inventory'] {
		root := os.join_path(base, id)
		host := map_fixture(root, id)!
		sources << map_source(root, Host{ ...host, identify: identify })!
	}
	assert checks.calls == 3
	for size in [1, 2, 3, 3] {
		before := checks.calls
		view := map_read(MapSession{sources[..size].clone()}, '{}')!
		assert view['products']!.as_array().len == size
		assert checks.calls - before == if size == 1 { 1 } else { 2 }
	}
	session := MapSession{sources}
	read := '{"tool":"map.view","args":{}}'
	// Neither a similarly privileged teammate nor a lost sign-in can
	// release a partial snapshot, even at the last product.
	for offset in [1, 2] {
		checks.switch_at = checks.calls + offset
		map_denied(session, read)!
		assert checks.calls == checks.switch_at
		checks.reject_at = checks.calls + offset
		map_denied(session, read)!
		assert checks.calls == checks.reject_at
	}
	for i in [0, 2] {
		events := audit_report(sources[i].root, 'anonymous', '', 10)!.as_map()['events']!.as_array()
		assert events.any(str_field(it.as_map(), 'action') == 'map.read'
			&& str_field(it.as_map(), 'outcome') == 'denied')
	}
	middle := sources[1]
	for host in [Host{ ...middle.host, user: '' },
		Host{ ...middle.host, user: teammate_identity()!.principal()! },
		Host{ ...middle.host, identify: teammate_identity }, Host{ ...middle.host, approval: '' }] {
		map_denied(MapSession{[sources[0], MapSource{ ...middle, host: host }, sources[2]]}, read)!
	}
	unbound := sources.map(MapSource{ ...it, host: Host{ ...it.host, user: '' } })
	map_denied(MapSession{unbound}, read)!
	assert map_read(session, '{}')!['products']!.as_array().len == 3
}

fn test_map_view_reloads_owner_grants_for_middle_product() ! {
	base := os.join_path(os.temp_dir(), 'hs-map-revoke-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	first := os.join_path(base, 'dispatch')
	root := os.join_path(base, 'returns')
	last := os.join_path(base, 'inventory')
	host := map_fixture(root, 'returns')!
	user := map_identity()!.principal()!
	owner := teammate_identity()!.principal()!
	mut policy := read_object(local(root, 'harness.json')!)!
	policy['roles'] = parse_json('{"reader":["map_view"]}')!
	policy['owners'] = strings_any([owner])
	policy['principals'] = json2.Any({
		user:  parse_json('{"agents":["mapper"],"audit":false,"roles":[]}')!
		owner: parse_json('{"agents":["mapper"],"audit":false,"roles":["reader"]}')!
	})
	path := local(root, 'roles.json')!
	write_new(path, pretty(policy))!
	pin := load_harness(root, path)!.broker.pin
	assert set_owner_grant(root, 'returns', pin, user, 'map_view', owner, true)!
	session := MapSession{[
		map_source(first, map_fixture(first, 'dispatch')!)!,
		map_source(root, Host{ ...host, path: path, approval: pin })!,
		map_source(last, map_fixture(last, 'inventory')!)!,
	]}
	products := map_read(session, '{}')!['products']!.as_array()
	assert products.len == 3
	assert products.any(str_field(it.as_map(), 'id') == 'returns'
		&& string_list(it.as_map(), 'permissions') == ['map.view'])
	assert set_owner_grant(root, 'returns', pin, user, 'map_view', owner, false)!
	map_denied(session, '{"tool":"map.view","args":{"product":"dispatch"}}')!
	events := audit_report(root, user, '', 20)!.as_map()['events']!.as_array()
	for outcome in ['success', 'failure'] {
		assert events.any(str_field(it.as_map(), 'action') == 'map.read'
			&& str_field(it.as_map(), 'outcome') == outcome)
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
	assert view['products']!.as_array()[0].as_map()['capabilities']! == parse_json('{
		"agents":[{"name":"viewer","skills":[{"name":"map_view","tools":["map.view"]}]}]
	}')!
	assert !view['layout']!.as_map()['editable']!.bool()
	map_denied(viewer, '{"tool":"map.layout","args":{"action":"move","id":"dispatch","x":0,"y":0}}')!
	map_denied(viewer, '{"tool":"case.message","product":"dispatch","args":{"id":"delivery-31","message":"Unauthorized"}}')!
	for raw in [
		'{"tool":"map.view","args":{},"actor":"curator"}',
		'{"tool":"map.view","args":{"root":"/"}}',
		'{"tool":"map.view","args":[]}',
		'{"tool":"map.layout","product":"dispatch","args":{"action":"move","id":"dispatch","x":0,"y":0}}',
		'{"tool":"map.layout","args":{"action":"move","id":"dispatch","x":0,"y":0,"products":["dispatch"]}}',
		'{"tool":"map.layout","args":{"action":"move","id":"dispatch","x":0.5,"y":0}}',
		'{"tool":"map.layout","args":{"action":"connect","from":"dispatch","to":"other"}}',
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

fn test_map_shows_authorized_skills_without_granting_their_tools() ! {
	root := os.join_path(os.temp_dir(), 'hs-map-capabilities-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	host := map_fixture(root, 'dispatch')!
	mut policy := read_object(local(root, 'harness.json')!)!
	mut agents := field(policy, 'agents').as_map().clone()
	agents['mapper'] = strings_any(['outcome', 'map_view', 'compare'])
	policy['agents'] = agents
	for denied in [false, true] {
		if denied {
			policy['directives'] = parse_json('[{"id":"local","standard":"Demo","statement":"Local only",
				"requires":[],"deny":["catalog.compare"],"denyIfMissing":[]}]')!
		}
		path := local(root, 'scoped-${denied}.json')!
		write_new(path, pretty(policy))!
		approved := Host{ ...host, path: path, approval: load_harness(root, path)!.broker.pin }
		session := map_session(root, approved, '')!
		view := map_read(session, '{}')!
		entry := view['products']!.as_array()[0].as_map()
		assert string_list(entry, 'permissions') == ['map.view']
		agent := entry['capabilities']!.as_map()['agents']!.as_array()[0].as_map()
		skills := agent['skills']!.as_array()
		if denied {
			assert skills.map(str_field(it.as_map(), 'name')) == ['map_view']
		} else {
			assert skills.map(str_field(it.as_map(), 'name')) == ['compare', 'map_view', 'outcome']
			assert string_list(skills[2].as_map(), 'tools') == ['catalog.compare', 'context.build']
		}
		map_denied(session, '{"tool":"context.build","product":"dispatch","args":{"query":"parcel"}}')!
	}
}

fn test_map_layout_is_shared_only_within_the_checked_portfolio() ! {
	base := os.join_path(os.temp_dir(), 'hs-map-layout-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	first := os.join_path(base, 'dispatch')
	second := os.join_path(base, 'returns')
	host := map_fixture(first, 'dispatch')!
	other := map_fixture(second, 'returns')!
	main := map_source(first, host)!
	peer := map_source(second, other)!
	session := MapSession{[main, peer]}
	before := map_read(session, '{}')!
	assert before['layout']!.as_map()['editable']!.bool()
	move := '{"tool":"map.layout","args":{"action":"move","id":"returns","x":-12,"y":46,"revision":0}}'
	link := '{"tool":"map.layout","args":{"action":"connect","from":"dispatch","to":"returns","revision":0}}'
	session.handle(parse_json(move)!.as_map())!
	board := session.handle(parse_json(link)!.as_map())!
	assert board.as_map()['editable']!.bool()
	assert board.as_map()['positions']!.as_array().len == 1
	assert board.as_map()['connections']!.as_array().len == 1
	teammate := MapSession{[
		map_source(first, Host{ ...host, identify: teammate_identity })!,
		map_source(second, Host{ ...other, identify: teammate_identity })!,
	]}
	after := map_read(teammate, '{"product":"dispatch"}')!
	assert after['layout']! == board
	assert after['index']! == before['index']!
	assert after['products']!.as_array()[0].as_map()['catalogDigest']! ==
		before['products']!.as_array()[0].as_map()['catalogDigest']!
	// View access to the second product alone must not authorize an edit
	// anywhere on this shared board, including to the primary's position.
	viewer := map_source(second, Host{ ...other, actor: 'viewer' })!
	limited := MapSession{[main, viewer]}
	assert !map_read(limited, '{}')!['layout']!.as_map()['editable']!.bool()
	map_denied(limited, move.replace('returns', 'dispatch'))!
	mismatched := MapSession{[main, MapSource{ ...peer, host: Host{ ...peer.host, approval: '' } }]}
	map_denied(mismatched, move)!
	map_denied(mismatched, '{"tool":"map.view","args":{}}')!
	assert map_read(session, '{}')!['layout']! == board
	// A direct skill call knows only the single local product. It must
	// neither return nor modify the portfolio layout stored at the same root.
	direct := host.call(first, Operation{
		action: 'cli.run'
		request: parse_json('{"skill":"map_view","args":{}}')!.as_map()
	})!
	assert direct.as_map()['layout']! == before['layout']!
	if _ := host.call(first, Operation{
		action: 'cli.run'
		request: parse_json(link.replace('"tool":"map.layout"', '"skill":"map_layout"'))!.as_map()
	}) {
		assert false, 'Cross-product connection without a checked portfolio'
	}
	for raw in [move, link] {
		if _ := teammate.handle(parse_json(raw)!.as_map()) {
			assert false, 'Session silently overwrote a map edit'
		} else {
			assert err is LayoutConflict
		}
	}
	assert map_read(teammate, '{}')!['layout']! == board
	drop := link.replace('connect', 'disconnect').replace('"revision":0','"revision":1')
	unlinked := teammate.handle(parse_json(drop)!.as_map())!
	assert unlinked.as_map()['removed']!.as_array()[0].as_map()['revision']!.int() == 2
	assert 'removed' !in map_read(limited, '{}')!['layout']!.as_map()
	assert unlinked.as_map()['connections']!.as_array().len == 0
	assert map_read(session, '{}')!['layout']! == unlinked
	events := audit_report(first, teammate_identity()!.principal()!, '', 100)!.as_map()['events']!.as_array()
	assert events.any(str_field(it.as_map(), 'action') == 'tool.map.layout'
		&& str_field(it.as_map(), 'outcome') == 'success')
	assert events.any(str_field(it.as_map(), 'action') == 'tool.map.layout'
		&& str_field(it.as_map(), 'outcome') == 'failure')
	assert !encode(events).contains('returns')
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

fn test_vroom_is_scoped_to_product_and_direct_reader() ! {
	base := os.join_path(os.temp_dir(), 'hs-vroom-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	first := os.join_path(base, 'dispatch')
	second := os.join_path(base, 'returns')
	host := map_fixture(first, 'dispatch')!
	other := map_fixture(second, 'returns')!
	session := MapSession{[map_source(first, host)!, map_source(second, other)!]}
	id := rand.uuid_v4()
	req := rand.uuid_v4()
	room := session.handle({
		'tool': json2.Any('vroom.write')
		'product': 'dispatch'
		'args': parse_json('{"action":"create","id":"${id}","requestId":"${req}","revision":0,"title":"Exceptions"}')!
	})!.as_map()
	assert str_field(room, 'id') == id
	view := map_read(session, '{}')!
	for p in field(view, 'products').as_array() {
		rooms := field(p.as_map(), 'vrooms').as_array()
		assert rooms.len == if str_field(p.as_map(), 'id') == 'dispatch' { 1 } else { 0 }
	}
	for product in ['returns', 'unknown'] {
		map_denied(session, '{"tool":"vroom.read","product":"${product}","args":{"id":"${id}"}}')!
		map_denied(session, '{"tool":"vroom.context","product":"${product}","args":{"id":"${id}","revision":1}}')!
		map_denied(session, '{"tool":"vroom.write","product":"${product}","args":{"action":"fork","id":"${rand.uuid_v4()}","requestId":"${rand.uuid_v4()}","revision":0,"sourceId":"${id}","sourceRevision":1,"title":"Copy"}}')!
	}
	viewer := MapSession{[map_source(first, Host{ ...host, actor: 'viewer' })!]}
	snapshot := field(map_read(viewer, '{}')!, 'products').as_array().first().as_map()
	assert 'vrooms' !in snapshot
	assert !encode(snapshot).contains('Exceptions')
	for tool in ['vroom.read', 'vroom.stats'] {
		map_denied(viewer, '{"tool":"${tool}","product":"dispatch","args":{}}')!
	}
	map_denied(viewer, '{"tool":"vroom.read","product":"dispatch","args":{"id":"${id}"}}')!
	map_denied(viewer, '{"tool":"vroom.read","product":"dispatch","args":{"query":"sensitive"}}')!
	map_denied(viewer, '{"tool":"vroom.read","product":"dispatch","args":{"id":"${id}","query":"sensitive"}}')!
	assert !os.exists(os.join_path(first, roomsearch.database('dispatch')))
	session.handle(parse_json('{"tool":"vroom.write","product":"dispatch","args":{"id":"${id}","action":"message","requestId":"${rand.uuid_v4()}","revision":1,"message":"The manifest arrived early"}}')!.as_map())!
	seen := '{"tool":"vroom.seen","product":"dispatch","args":{"id":"${id}","answerRevision":2}}'
	map_denied(viewer, seen)!
	map_denied(session, seen.replace('dispatch','returns'))!
	map_denied(session, seen.replace('dispatch','missing'))!
	map_denied(session, seen.replace('"args"', '"user":"spoof","args"'))!
	map_denied(session, seen.replace('"args"', '"args":[],"unexpected"'))!
	for invalid in ['0', '-1', '2.5', '"2"', 'true', 'null', '2147483648', '2,"actor":"mapper"', '2'] {
		map_denied(session, seen.replace('":2}', '":' + invalid + '}'))!
	}
	assert !os.exists(os.join_path(first, '.hashstack', 'readmarks.sqlite'))
	assert !os.exists(os.join_path(second, '.hashstack', 'readmarks.sqlite'))
	page_request := '{"tool":"vroom.read","product":"dispatch","args":{"id":"${id}","entries":{"limit":1}}}'
	map_denied(viewer, page_request)!
	map_denied(session, page_request.replace('dispatch','returns'))!
	for malformed in ['"limit":0','"limit":101','"limit":1.5','"limit":"5"','"order":"ascending"',
		'"limit":1,"order":"random"','"limit":1,"atRevision":3','"limit":1,"actor":"viewer"'] {
		map_denied(session, page_request.replace('"limit":1',malformed))!
	}
	for mixed in ['"query":"manifest"','"files":true','"since":1','"limit":3','"revision":2'] {
		map_denied(session, page_request.replace('"entries":',mixed + ',"entries":'))!
	}
	page := session.handle(parse_json(page_request)!.as_map())!.as_map()
	assert field(page, 'revision').int() == 2 && field(page, 'total').int() == 1
	items := field(page, 'items').as_array()
	assert items.len == 1 && str_field(items[0].as_map(), 'message') == 'The manifest arrived early'
	assert 'actor' !in items[0].as_map() && 'tasks' !in page
	search := '{"tool":"vroom.read","product":"dispatch","args":{"query":"manifest"}}'
	hits := field(session.handle(parse_json(search)!.as_map())!.as_map(), 'hits').as_array()
	assert hits.len == 1 && str_field(hits[0].as_map(), 'id') == id
	assert field(session.handle(parse_json(search.replace('dispatch', 'returns'))!.as_map())!.as_map(), 'hits').as_array().len == 0
	map_denied(session, search.replace('dispatch', 'unknown'))!
	for args in ['"query":"a","since":1', '"query":"a","before":1', '"before":1,"id":"${id}"',
		'"query":"a","id":"${id}","before":0', '"query":"a","id":"${id}","limit":21',
		'"query":"a","limit":101', '"query":"a","id":""', '"query":"a","product":"returns"',
		'"query":"a","id":"${id}","since":0', '"query":"a","id":"${id}","limit":1.5'] {
		map_denied(session, '{"tool":"vroom.read","product":"dispatch","args":{'+args+'}}')!
	}
	// Even a different principal with the same grants cannot take over
	// the signed-in session between the scan and publication.
	source := session.sources[0]
	for request in [search, page_request] {
		checks := chan bool{cap: 8}
		switch_user := fn [checks] () !Identity {
			checks <- true
			if checks.len == 1 { return map_identity()! }
			return teammate_identity()!
		}
		switched := MapSession{[MapSource{first, Host{...source.host, identify: switch_user}, 'dispatch'}]}
		map_denied(switched, request)!
		assert checks.len >= 2
	}
}

fn handoff_fixture_write(session MapSession, product string, id string, revision int, text string) ! {
	mut args := {
		'id': json2.Any(id)
		'requestId': rand.uuid_v4()
		'revision': revision
	}
	if revision == 0 {
		args['action'] = 'create'
		args['title'] = text
	} else {
		args['action'] = 'message'
		args['message'] = text
	}
	session.handle({'tool':json2.Any('vroom.write'), 'product':product, 'args':json2.Any(args)})!
}

fn set_reference_grant(root string, host Host, uri string, to string) !MapSource {
	path := local(root, 'harness.json')!
	mut policy := read_object(path)!
	mut principals := field(policy, 'principals').as_map().clone()
	user := map_identity()!.principal()!
	mut binding := field(principals,user).as_map().clone()
	mut grants := []json2.Any{}
	if uri != '' { grants << json2.Any({'reference':json2.Any(uri), 'to':to}) }
	binding['referenceGrants'] = grants
	principals[user] = binding
	policy['principals'] = principals
	os.write_file(path, pretty(policy))!
	return map_source(root,Host{ ...host, approval:load_harness(root,'')!.broker.pin })!
}

fn test_cross_product_handoff_requires_the_exact_source_projection_and_destination() ! {
	base := os.join_path(os.temp_dir(), 'hs-handoff-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	first := os.join_path(base, 'dispatch')
	second := os.join_path(base, 'returns')
	host := map_fixture(first, 'dispatch')!
	other := map_fixture(second, 'returns')!
	destination := map_source(first,host)!
	ungoverned := MapSession{[destination,map_source(second,other)!]}
	id := rand.uuid_v4()
	alt := rand.uuid_v4()
	src := rand.uuid_v4()
	handoff_fixture_write(ungoverned, 'dispatch',id,0,'Destination')!
	handoff_fixture_write(ungoverned, 'dispatch',alt,0,'Other destination')!
	handoff_fixture_write(ungoverned, 'returns',src,0,'Private source')!
	handoff_fixture_write(ungoverned, 'returns',src,1,'Check delivery before release.')!
	handoff_fixture_write(ungoverned, 'returns',src,2,'Unselected message')!
	to := 'vroom://dispatch/' + id
	from := 'vroom://returns/' + src
	uri := from + '/entry/2'
	request := '{"tool":"vroom.handoff","product":"dispatch","args":{"id":"${id}","revision":1,"stage":"release","template":"brief","objective":"Plan release","references":["${uri}","${to}/summary/1"]}}'
	map_denied(ungoverned, request)!
	allowed := MapSession{[destination,set_reference_grant(second,other,uri,to)!]}
	result := allowed.handle(parse_json(request)!.as_map())!.as_map()
	prompt := str_field(result,'prompt')
	assert prompt.contains('Check delivery before release.')
	assert prompt.contains('Destination')
	assert !prompt.contains('Private source') && !prompt.contains('Unselected message')
	assert !prompt.contains(map_identity()!.principal()!)
	assert field(result,'bytes').int() == prompt.len
	assert field(result,'references').as_array().len == 2
	assert field(field(result,'graph').as_map(),'nodes').as_array().len == 6
	assert str_field(allowed.handle(parse_json(request)!.as_map())!.as_map(),'digest') == str_field(result,'digest')
	for bad in [request.replace(uri,from + '/entry/3'),request.replace(uri,from + '/summary/2'),
		request.replace(id,alt),request.replace(uri,uri + '?grant'),request.replace(uri,to + '/summary/1'),
		request.replace('Plan release','password=fictional'),request.replace('release','invalid')] {
		map_denied(allowed,bad)!
	}
	// Changing policy invalidates the existing source pin. A new pin with
	// an explicitly empty allowlist also blocks same-product transfers.
	revoked := MapSession{[destination,set_reference_grant(second,other,'','')!]}
	map_denied(allowed,request)!
	map_denied(revoked,request)!
	map_denied(revoked,'{"tool":"vroom.handoff","product":"returns","args":{"id":"${src}","revision":3,"stage":"verify","template":"review","objective":"Review","references":["${uri}"]}}')!
}

fn test_context_reference_releases_only_a_granted_case_field_at_a_known_hash() ! {
	root := os.join_path(os.temp_dir(), 'hs-field-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	host := map_fixture(root, 'dispatch')!
	session := map_session(root,host,'')!
	id := rand.uuid_v4()
	handoff_fixture_write(session,'dispatch',id,0,'Review')!
	open_map_case(session, 'dispatch')!
	record := session.handle(parse_json('{"tool":"context.get","product":"dispatch","args":{"id":"case:delivery-31"}}')!.as_map())!.as_map()
	to := 'vroom://dispatch/' + id
	uri := to + '/context/' + str_field(record,'hash').all_after('sha256:') + '/description'
	request := '{"tool":"vroom.handoff","product":"dispatch","args":{"id":"${id}","revision":1,"stage":"release","template":"brief","objective":"Plan release","references":["${uri}"]}}'
	map_denied(session,request)!
	allowed := MapSession{[set_reference_grant(root,host,uri,to)!]}
	result := allowed.handle(parse_json(request)!.as_map())!.as_map()
	assert str_field(field(result,'references').as_array()[0].as_map(),'text') == 'Verify queue owner'
	assert !encode(result).contains('route-exceptions')
	assert !encode(result).contains('delivery-31')
	map_denied(allowed,request.replace('/description','/intent'))!
	allowed.handle(parse_json('{"tool":"case.message","product":"dispatch","args":{"id":"delivery-31","message":"Private follow up"}}')!.as_map())!
	map_denied(allowed,request)!
}

fn test_plugin_settings_are_scoped_to_the_signed_in_reader_and_selected_product() ! {
	base := os.join_path(os.temp_dir(), 'hs-plugins-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	first := os.join_path(base, 'dispatch')
	second := os.join_path(base, 'returns')
	host := map_fixture(first, 'dispatch')!
	other := map_fixture(second, 'returns')!
	primary := map_source(first, host)!
	secondary := map_source(second, other)!
	session := MapSession{[primary, secondary]}
	read := '{"tool":"plugins.read","product":"returns","args":{}}'
	save := '{"tool":"plugins.save","product":"returns","args":{"revision":0,"plugins":["pi.context"],"on":false}}'
	request := parse_json(read)!.as_map()
	start := session.handle(request)!
	assert field(start.as_map(), 'revision').int() == 0
	for raw in [
		read.replace('returns', 'missing'),
		read.replace(',"product":"returns"', ''),
		read.replace('{}', '{"user":"someone"}'),
		read.replace('{}', '[]'),
		save.replace('pi.context', 'pi.auth'),
		save.replace('"pi.context"', 'false'),
		save.replace('"pi.context"', ''),
		save.replace('false', '"false"'),
		save.replace('false', 'false,"others":"leave"'),
		save.replace('false', 'false,"user":"spoofed"'),
		save.replace('false', 'false,"required":["pi.context"]'),
		save.replace(':0,', ':-1,'),
		save.replace(':0,', ':0.5,'),
		save.replace(':0,', ':4294967296,'),
		save.replace(':0,', ':"0",'),
	] {
		map_denied(session, raw)!
	}
	assert encode(session.handle(request)!) == encode(start)
	change := session.handle(parse_json(save)!.as_map())!.as_map()
	assert field(change, 'revision').int() == 1 && field(change, 'applied').bool()
	map_denied(session, save)!
	products := field(map_read(session, '{}')!, 'products').as_array()
	assert field(field(products[0].as_map(), 'plugins').as_map(), 'revision').int() == 0
	assert field(field(products[1].as_map(), 'plugins').as_map(), 'revision').int() == 1
	peer := map_source(second, Host{ ...other, identify: teammate_identity })!
	assert encode(MapSession{[peer]}.handle(request)!) == encode(start)
	map_denied(MapSession{[primary, peer]}, read)!
	viewer := MapSession{[map_source(second, Host{ ...other, actor: 'viewer' })!]}
	map_denied(viewer, read)!
	map_denied(viewer, save.replace(':0,', ':1,'))!
	assert 'plugins' !in field(map_read(viewer, '{}')!, 'products').as_array()[0].as_map()
	// A different signed-in principal cannot reuse the launcher's open session.
	changed := MapSource{ ...secondary, host: Host{ ...secondary.host, identify: teammate_identity } }
	map_denied(MapSession{[changed]}, read)!
	map_denied(MapSession{[changed]}, save.replace(':0,', ':1,'))!
	assert field(session.handle(request)!.as_map(), 'revision').int() == 1
}

fn test_preferences_failure_disables_only_the_affected_map_controls() ! {
	root := os.join_path(os.temp_dir(), 'hs-plugin-db-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	host := map_fixture(root, 'dispatch')!
	session := MapSession{[map_source(root, host)!]}
	id := rand.uuid_v4()
	handoff_fixture_write(session, 'dispatch', id, 0, 'Still readable')!
	path := os.join_path(root, '.hashstack', 'plugin-preferences.sqlite')
	os.write_file(path, 'not a preference database')!
	products := field(map_read(session, '{}')!, 'products').as_array()
	settings := field(products[0].as_map(), 'plugins').as_map()
	assert str_field(settings, 'status') == 'unavailable'
	for row in field(settings, 'states').as_array() {
		assert !field(row.as_map(), 'on').bool() && !field(row.as_map(), 'available').bool()
	}
	map_denied(session, '{"tool":"plugins.read","product":"dispatch","args":{}}')!
	map_denied(session, '{"tool":"vroom.read","product":"dispatch","args":{"query":"test"}}')!
	map_denied(session, '{"tool":"vroom.context","product":"dispatch","args":{"id":"${id}","revision":1}}')!
	data := session.handle(parse_json('{"tool":"vroom.read","product":"dispatch","args":{"id":"${id}"}}')!.as_map())!
	assert str_field(data.as_map(), 'title') == 'Still readable'
	assert os.read_file(path)! == 'not a preference database'
}

fn test_dashboard_checks_each_launchers_grants_and_active_rooms_on_every_read() ! {
	base := os.join_path(os.temp_dir(), 'hs-dashboard-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	first := os.join_path(base, 'dispatch')
	second := os.join_path(base, 'returns')
	host := map_fixture(first, 'dispatch')!
	other := map_fixture(second, 'returns')!
	primary := map_source(first, host)!
	secondary := map_source(second, other)!
	session := MapSession{[primary, secondary]}
	id := rand.uuid_v4()
	handoff_fixture_write(session, 'returns', id, 0, 'Never copy this title')!
	get := parse_json('{"tool":"dashboard.read","args":{}}')!.as_map()
	start := session.handle(get)!
	assert field(start.as_map(), 'revision').int() == 0
	save := '{"tool":"dashboard.save","args":{"revision":0,"theme":"grove","tiles":[{"id":"product:dispatch","size":"small"},{"id":"metric:returns:cases","size":"wide"},{"id":"metric:returns:rooms","size":"small"},{"id":"room:returns:${id}","size":"large"}]}}'
	post := parse_json(save)!.as_map()
	saved := session.handle(post)!
	assert field(saved.as_map(), 'revision').int() == 1
	assert !encode(saved).contains('Never copy this title')
	assert encode(session.handle(get)!) == encode(saved)
	if _ := session.handle(post) {
		assert false, 'Accepted stale dashboard revision'
	} else {
		assert err.msg() == 'Dashboard revision conflict'
	}
	// Each agent sees only its current grants, even on a previously saved board.
	viewer := MapSession{[primary, map_source(second, Host{ ...other, actor: 'viewer' })!]}
	limited := viewer.handle(get)!.as_map()
	assert field(limited, 'tiles').as_array().len == 1
	assert !encode(limited).contains('returns')
	map_denied(viewer, save.replace('"revision":0', '"revision":1'))!
	assert encode(session.handle(get)!) == encode(saved)
	// A different user, or a different portfolio, gets a different board.
	teammate := MapSession{[map_source(first, Host{ ...host, identify: teammate_identity })!,
		map_source(second, Host{ ...other, identify: teammate_identity })!]}
	assert encode(teammate.handle(get)!) == encode(start)
	assert encode(MapSession{[primary]}.handle(get)!) == encode(start)
	for raw in ['{"tool":"dashboard.read","args":{"user":"someone"}}',
		'{"tool":"dashboard.read","args":{},"product":"returns"}',
		'{"tool":"dashboard.save","args":[]}', '{"tool":"dashboard.read"}'] {
		map_denied(session, raw)!
	}
	map_denied(MapSession{[primary, teammate.sources[1]]}, encode(get))!
	changed := MapSource{ ...secondary, host: Host{ ...secondary.host, identify: teammate_identity } }
	map_denied(MapSession{[primary, changed]}, encode(get))!
	session.handle(parse_json('{"tool":"vroom.write","product":"returns","args":{"action":"archive","id":"${id}","requestId":"${rand.uuid_v4()}","revision":1}}')!.as_map())!
	after := session.handle(get)!.as_map()
	assert field(after, 'revision').int() == 1
	assert field(after, 'tiles').as_array().len == 3
	assert !encode(after).contains(id)
	map_denied(session, save.replace('"revision":0', '"revision":1'))!
}

struct MapLinkLog {
mut:
	frames []string
	finished bool
	lost bool
}

// The same signed-in execution path runs on any ordered byte transport.
// Use the map fixture to exercise the actual broker, durable reader and
// product boundary on every OS, without requiring a live OAuth server.
fn test_map_subscription_uses_the_selected_product_over_memory() ! {
	base := os.join_path(os.temp_dir(), 'hs-stream-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	first := os.join_path(base, 'dispatch')
	second := os.join_path(base, 'returns')
	host := map_fixture(first, 'dispatch')!
	other := map_fixture(second, 'returns')!
	sources := [map_source(first, host)!, map_source(second, other)!]
	session := MapSession{sources}
	id := rand.uuid_v4()
	handoff_fixture_write(session, 'dispatch', id, 0, 'Packing line')!
	handoff_fixture_write(session, 'returns', id, 0, 'Different product')!
	handoff_fixture_write(session, 'dispatch', id, 1, 'Confirm the manifest')!
	for allowed in [true, false] {
		origin := if allowed {
			sources[0]
		} else {
			map_source(first, Host{ ...host, actor: 'viewer' })!
		}
		mut stream := RoomLink{
			room: id
			source: origin
			channel: chord.link_channel(chord.LinkChannelOptions{
				codec: .text
				incarnation: rand.uuid_v4()
				calls: i64(1)
			}, 0)!
		}
		mut local, mut client := chord.memory_link_pair()
		mut log := &MapLinkLog{}
		mut connection := chord.telling_link(mut local, chord.TellingLinkEvents{
			link_lost: fn [mut log] () { log.lost = true }
			link_closed: fn [mut log] () { log.finished = true }
		})
		client.on_message(fn [mut client, mut log] (bytes []u8) {
			log.frames << bytes.bytestr()
			match log.frames.len {
				1 {
					client.send('["h",5,"00000000-0000-4000-8000-000000000001",1]'.bytes())
					client.send('["H",1,"hashish.vroom.watch",1,"8bb526bc07a20964",[0,{"since":0}],["hashish",{}]]'.bytes())
				}
				2 {
					client.send('["a"]'.bytes())
					client.send('["R",1]'.bytes())
				}
				else {}
			}
		})
		mut failed := false
		stream.run(mut connection, fn [mut client] () ! {
			if client.pump(16) == 0 { return error('Stalled Vroom test reader') }
		}) or { failed = true }
		client.pump(16)
		assert client.is_closed() && local.is_closed() && log.lost && !log.finished
		assert failed == !allowed
		assert log.frames[0].starts_with('["h",5,')
		if allowed {
			assert log.frames.len == 2
			assert log.frames[1].starts_with('["b",')
			assert log.frames[1].contains('Confirm the manifest')
			assert !log.frames[1].contains('Different product')
			assert stream.cursor == 2 && !stream.outstanding
		} else {
			assert log.frames.len == 1 && stream.cursor == 0
		}
	}
}

fn test_map_preserves_exact_usage_in_nested_metric_rows() {
	wide := i64(9007199254740993)
	row := json2.Any({
		'responses': json2.Any(i64(9007199254740991))
		'inputTokens': json2.Any(wide)
		'outputTokens': json2.Any(max_i64)
		'model': json2.Any('test-model')
	})
	result := map_metric_numbers({'models': json2.Any([row])})
	display := field(result.as_map(), 'models').as_array()[0].as_map()
	assert field(display, 'responses') == json2.Any(i64(9007199254740991))
	assert str_field(display, 'inputTokens') == wide.str()
	assert str_field(display, 'outputTokens') == max_i64.str()
	assert str_field(display, 'model') == 'test-model'
	assert field(row.as_map(), 'inputTokens') == json2.Any(wide)
}

// Re-execute this test binary as the product host with a synthetic identity.
// Everything after identity lookup uses the same policy, store and pipe as
// the installed binary. The signed-in HTTPS suite covers the keystore.
fn testsuite_begin() {
	$if !windows { os.signal_ignore(.pipe) }
	if os.args.len != 6 || os.args[1] != 'vroom' || os.args[2] != 'link' { return }
	root := os.args[5].all_after_first('--root=')
	source := map_source(root, Host{ ...harness_host(''), identify: map_identity }) or { exit(2) }
	serve_source_link(source, os.args[3], os.args[4]) or { exit(3) }
	exit(0)
}

const map_test_origin = 'http://127.0.0.1:12345'

fn remote_greeting(product string, id string, cursor int) string {
	return '{"sequence":0,"frames":[["h",5,"00000000-0000-7000-8000-000000000001",1],'
		+ '["H",1,"hashish.vroom.watch",2,"1f2270ae50d2c9df",[0,{"since":' + cursor.str()
		+ '}],["hashish",{"product":"' + product + '","room":"' + id + '"}]]]}'
}

struct RemoteProbe {
mut:
	key   string
	turn  int
	log   []string
}

fn (mut peer RemoteProbe) step(mut host RemoteHost, body string) !bool {
	raw := host.handle(map_test_origin, peer.key, body)!
	result := parse_json(raw)!.as_map()
	if peer.turn == 0 {
		peer.key = str_field(result, 'link')
		assert peer.key.len == 64
	} else {
		assert 'link' !in result
	}
	peer.turn++
	assert field(result, 'next').int() == peer.turn
	for tuple in field(result, 'frames').as_array() {
		peer.log << encode(tuple)
	}
	return field(result, 'closed').bool()
}

fn (mut peer RemoteProbe) send(mut host RemoteHost, frames string) !bool {
	return peer.step(mut host, '{"sequence":' + peer.turn.str() + ',"frames":[' + frames + ']}')!
}

fn (mut peer RemoteProbe) wait_for(mut host RemoteHost, wanted string) ! {
	clock := time.new_stopwatch()
	for !peer.log.any(it.starts_with(wanted)) {
		if clock.elapsed() > 10 * time.second { return error('Timed out waiting for ' + wanted) }
		time.sleep(30 * time.millisecond)
		assert !peer.send(mut host, '')!
	}
}

fn test_remote_two_products_hold_queue_cancel_release_and_resume() ! {
	base := os.join_path(os.temp_dir(), 'hs-relay-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	mut sources := []MapSource{}
	for product in ['dispatch', 'returns'] {
		root := os.join_path(base, product)
		sources << map_source(root, map_fixture(root, product)!)!
	}
	session := MapSession{sources}
	id := rand.uuid_v4()
	for source in sources {
		handoff_fixture_write(session, source.product, id, 0, source.product + ' only')!
	}
	mut host := RemoteHost{session: session, clock: time.new_stopwatch()}
	defer { host.sweep(max_i64) }
	mut left := RemoteProbe{}
	mut right := RemoteProbe{}
	assert !left.step(mut host, remote_greeting('dispatch', id, 0))!
	assert !right.step(mut host, remote_greeting('returns', id, 0))!
	assert left.key != right.key && host.links.len == 2
	left.wait_for(mut host, '["b",')!
	right.wait_for(mut host, '["b",')!
	assert left.log.len == 2 && left.log[0].ends_with(',8]')
	assert left.log[1].contains('dispatch only') && !left.log[1].contains('returns only')
	assert right.log[1].contains('returns only') && !right.log[1].contains('dispatch only')
	assert host.links.all(it.waiting && it.bound && it.cursor == 0)
	// A mismatched web origin and stale or skipped turn cannot grant credit.
	for epoch in [left.turn - 1, left.turn, left.turn + 1] {
		origin := if epoch == left.turn { 'http://127.0.0.1:12346' } else { map_test_origin }
		if _ := host.handle(origin, left.key, '{"sequence":' + epoch.str() + ',"frames":[["a"]]}') {
			assert false
		}
	}
	assert host.links.all(it.waiting && it.cursor == 0)
	// A call can see the new revision while an unacknowledged page still
	// blocks state. Two aborts discard an active and a queued result.
	handoff_fixture_write(session, 'dispatch', id, 1, 'New message')!
	assert !left.send(mut host, '["c",1,1,0],["c",2,1,0],["c",3,1,0],["c",4,1,0],["x",3],["x",1]')!
	left.wait_for(mut host, '["r",4,')!
	assert left.log[2..] == ['["r",2,[0,2]]', '["r",4,[0,2]]']
	assert host.links[0].waiting && host.links[0].cursor == 0
	// Read both process writers on every native target. Only forwarded
	// calls have traces. A valid late result still closes the parent span.
	scope := host.links[0].up.status().peer
	user := sources[0].host.user
	for call in [1, 2, 3, 4] {
		trace := revision_trace(scope, call)!
		report := audit_report(sources[0].root, user, trace, 10)!.as_map()
		rows := field(report, 'events').as_array()
		if call == 3 {
			assert rows.len == 0
			continue
		}
		assert rows.len == 4
		assert rows.map(str_field(it.as_map(), 'outcome')) == ['success', 'success', 'started', 'started']
		assert rows.map(str_field(it.as_map(), 'action')) == ['chord.call', 'chord.method', 'chord.method', 'chord.call']
		for i, row in rows {
			event := row.as_map()
			assert str_field(event, 'trace') == trace && str_field(event, 'user') == user
			if i in [1, 2] {
				assert str_field(event, 'parentId') == trace
				assert str_field(event, 'spanId') == 'method:' + scope + ':' + call.str()
			} else {
				assert 'parentId' !in event && str_field(event, 'spanId') == trace
			}
		}
		assert !encode(json2.Any(rows)).contains(id)
		other := audit_report(sources[1].root, user, trace, 10)!.as_map()
		assert field(other, 'events').as_array().len == 0
	}
	assert !left.send(mut host, '["a"]')!
	left.wait_for(mut host, '["s",')!
	assert left.log.last().contains('New message') && host.links[0].cursor == 1
	assert left.send(mut host, '["R",1]')!
	if _ := left.send(mut host, '') { assert false, 'Released link was reusable' }
	assert host.links.len == 1 && host.links[0].source.product == 'returns'
	mut resumed := RemoteProbe{}
	assert !resumed.step(mut host, remote_greeting('dispatch', id, 1))!
	resumed.wait_for(mut host, '["b",')!
	assert resumed.log.last().contains('New message') && !resumed.log.last().contains('dispatch only')
	assert resumed.key != left.key
	mut expired := host.links[0]
	host.sweep(expired.renewed + 30000)
	assert expired.closed && expired.child == none
}

fn test_remote_never_routes_unapproved_targets_and_retires_on_permission_loss() ! {
	base := os.join_path(os.temp_dir(), 'hs-link-guard-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	host := map_fixture(base, 'dispatch')!
	source := map_source(base, host)!
	id := rand.uuid_v4()
	session := MapSession{[source]}
	handoff_fixture_write(session, 'dispatch', id, 0, 'Private room')!
	view := map_source(base, Host{ ...host, actor: 'viewer' })!
	mut denied := RemoteHost{session: MapSession{[view]}, clock: time.new_stopwatch()}
	request := remote_greeting('dispatch', id, 0)
	if _ := denied.handle(map_test_origin, '', request) { assert false }
	assert denied.links.len == 0
	mut active := RemoteHost{session: session, clock: time.new_stopwatch()}
	defer { active.sweep(max_i64) }
	for bad in [request.replace('dispatch', 'unknown'), request.replace(id, 'bad-room'),
		request.replace('hashish.vroom.watch', 'hashish.vroom.write'),
		request.replace('1f2270ae50d2c9df', '8bb526bc07a20964'),
		request.replace('{"since":0}', '{"since":0,"user":"foreign"}'),
		request.replace('"product":', '"product":"other","product":'),
		request.replace(']]]}', '],{"kind":"owner"}]]}'),
		request.replace('["H",', '["@",8,["H",').replace(']]]}', ']]]]}')] {
		if _ := active.handle(map_test_origin, '', bad) { assert false }
		assert active.links.len == 0
	}
	mut reader := RemoteProbe{}
	assert !reader.step(mut active, request)!
	reader.wait_for(mut active, '["b",')!
	assert !reader.send(mut active, '["a"]')!
	handoff_fixture_write(session, 'dispatch', id, 1, 'Protected update')!
	path := local(base, 'harness.json')!
	old := os.read_file(path)!
	os.write_file(path, '{}')!
	if _ := reader.send(mut active, '["c",7,1,0]') { assert false }
	assert active.links.len == 0
	os.write_file(path, old)!
	if _ := reader.send(mut active, '') { assert false }
	assert !reader.log.join('').contains('Protected update')
}

struct RelayIdentity {
mut:
	watch   ?&RemoteLink
	tripped bool
}

// Change the identity between checking a new turn and publishing its reply.
// The relay must discard an already prepared frame and retire the sibling
// link for the same principal and product. Another product stays connected.
fn test_remote_rechecks_the_subject_before_delivering_a_buffered_page() ! {
	base := os.join_path(os.temp_dir(), 'hs-relay-user-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	mut checks := &RelayIdentity{}
	identify := fn [mut checks] () !Identity {
		if pending := checks.watch {
			if pending.waiting {
				checks.tripped = true
				return teammate_identity()!
			}
		}
		return map_identity()!
	}
	mut sources := []MapSource{}
	for product in ['dispatch', 'returns'] {
		root := os.join_path(base, product)
		host := map_fixture(root, product)!
		sources << map_source(root, Host{ ...host, identify: identify })!
	}
	session := MapSession{sources}
	id := rand.uuid_v4()
	for source in sources {
		handoff_fixture_write(session, source.product, id, 0, source.product + ' only')!
	}
	mut host := RemoteHost{session: session, clock: time.new_stopwatch()}
	defer { host.sweep(max_i64) }
	mut a := RemoteProbe{}
	mut b := RemoteProbe{}
	mut c := RemoteProbe{}
	assert !a.step(mut host, remote_greeting('dispatch', id, 0))!
	assert !b.step(mut host, remote_greeting('dispatch', id, 0))!
	assert !c.step(mut host, remote_greeting('returns', id, 0))!
	a.wait_for(mut host, '["b",')!
	assert !a.send(mut host, '["a"]')!
	handoff_fixture_write(session, 'dispatch', id, 1, 'Private second page')!
	link := host.links[0]
	assert !link.waiting
	checks.watch = link
	wait := time.new_stopwatch()
	for !checks.tripped {
		assert wait.elapsed() < 10 * time.second
		if _ := a.send(mut host, '') {
			assert !checks.tripped
			time.sleep(25 * time.millisecond)
		} else {
			assert checks.tripped
		}
	}
	assert link.offered == 2 && link.cursor == 1
	checks.watch = none
	assert link.closed && link.child == none
	assert host.links.len == 1 && host.links[0].source.product == 'returns'
	if _ := b.send(mut host, '') { assert false }
	assert !a.log.join('').contains('Private second page')
	c.wait_for(mut host, '["b",')!
	assert c.send(mut host, '["R",1]')!
	assert host.links.len == 0
}

fn test_personal_preferences_follow_primary_person_across_product_pages_only() ! {
	base := os.join_path(os.temp_dir(), 'hs-personal-view-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	root := os.join_path(base, 'dispatch')
	other := os.join_path(base, 'returns')
	host := map_fixture(root, 'dispatch')!
	secondary := map_fixture(other, 'returns')!
	first := map_source(root, host)!
	session := MapSession{[first, map_source(other, secondary)!]}
	single := MapSession{[map_source(root, host)!]}
	read := '{"tool":"preferences.read","args":{"key":"pi.transcript.detail"}}'
	save := '{"tool":"preferences.save","args":{"key":"pi.transcript.detail","version":1,"value":4,"revision":0}}'
	req := parse_json(read)!.as_map()
	initial := session.handle(req)!
	assert field(initial.as_map(), 'value').int() == 2
	assert field(initial.as_map(), 'revision').int() == 0
	for raw in [
		read.replace('"args"', '"product":"dispatch","args"'),
		read.replace('"key"', '"user":"other","key"'),
		save.replace('detail', 'missing'),
		save.replace('detail', 'detail..v'),
		save.replace('"version":1', '"version":0'),
		save.replace('"version":1', '"version":2'),
		save.replace('"revision":0', '"revision":0.1'),
		save.replace('"revision":0', '"revision":-1'),
		save.replace('"revision":0', '"revision":4294967296'),
		save.replace('"revision":0', '"revision":"0"'),
		save.replace('"value":4', '"value":false'),
		save.replace('"value":4', '"value":"4"'),
		save.replace('"value":4', '"value":null'),
		save.replace('"value":4', '"value":3.5'),
		save.replace('"value":4', '"value":5'),
		save.replace('"value":4', '"user":"other"'),
		save.replace('"value":4', '"value":4,"schema":{}'),
	] {
		map_denied(session, raw)!
	}
	assert encode(session.handle(req)!) == encode(initial)
	saved := session.handle(parse_json(save)!.as_map())!
	assert field(saved.as_map(), 'value').int() == 4
	assert field(saved.as_map(), 'revision').int() == 1
	assert encode(saved) == encode(single.handle(req)!)
	map_denied(single, save)!
	view := map_read(session, '{}')!
	assert encode(field(view, 'personalDetail')) == encode(saved)
	assert !encode(field(view, 'products')).contains('pi.transcript.detail')
	assert !os.exists(os.join_path(other, '.hashstack', 'personal-preferences.sqlite'))
	peer := map_source(root, Host{ ...host, identify: teammate_identity })!
	assert encode(MapSession{[peer]}.handle(req)!) == encode(initial)
	viewer := MapSession{[map_source(root, Host{ ...host, actor: 'viewer' })!]}
	assert 'personalDetail' !in map_read(viewer, '{}')!
	changed := MapSource{ ...first, host: Host{ ...first.host, identify: teammate_identity } }
	for denied in [viewer, MapSession{[first, peer]}, MapSession{[changed]}] {
		map_denied(denied, read)!
		map_denied(denied, save.replace(':0}', ':1}'))!
	}
	assert encode(single.handle(req)!) == encode(saved)
	os.write_file(os.join_path(root, '.hashstack', 'personal-preferences.sqlite'), 'broken')!
	assert 'personalDetail' !in map_read(session, '{}')!
	map_denied(session, read)!
	map_denied(session, save.replace(':0}', ':1}'))!
}

fn test_browser_languages_are_private_presentation_not_case_filters() ! {
	root := os.join_path(os.temp_dir(), 'hs-ui-language-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	host := map_fixture(root, 'dispatch')!
	session := MapSession{[map_source(root, host)!]}
	peer := MapSession{[map_source(root, Host{ ...host, identify: teammate_identity })!]}
	guest := MapSession{[map_source(root, Host{ ...host, actor: 'viewer' })!]}
	open_map_case(session, 'dispatch')!
	plain := map_read(session, '{"status":"open"}')!
	assert 'presentation' !in plain
	german := map_read(session, '{"status":"open","uiLanguages":["de-DE"]}')!
	assert encode(field(german, 'index')) == encode(field(plain, 'index'))
	assert encode(field(german, 'products')) == encode(field(plain, 'products'))
	ui := field(german, 'presentation').as_map()
	assert str_field(ui, 'locale') == 'de'
	assert str_field(field(ui, 'labels').as_map(), 'pi.chrome.thisBrowser') == 'Dieser Browser'
	assert 'settings' in ui
	for request in [
		'{"key":"pi.chrome.language","value":"de","version":1,"revision":0}',
		'{"key":"pi.chrome.theme","value":"dark","version":1,"revision":0}',
	] {
		save := '{"tool":"preferences.save","args":' + request + '}'
		session.handle(parse_json(save)!.as_map())!
		map_denied(guest, save)!
	}
	hints := '{"uiLanguages":["en-US"]}'
	reopened := MapSession{[map_source(root, host)!]}
	saved := field(map_read(reopened, hints)!, 'presentation').as_map()
	assert str_field(saved, 'locale') == 'de'
	assert str_field(saved, 'scheme') == 'dark'
	other := field(map_read(peer, hints)!, 'presentation').as_map()
	assert str_field(other, 'locale') == 'en'
	assert str_field(other, 'scheme') == 'system'
	limited := field(map_read(guest, hints)!, 'presentation').as_map()
	assert 'settings' !in limited
	assert str_field(limited, 'locale') == 'en'
	for bad in ['"de"', '["<script>"]','["../de"]','[{"user":"someone"}]'] {
		map_denied(session, '{"tool":"map.view","args":{"uiLanguages":' + bad + '}}')!
	}
	map_denied(session, '{"tool":"map.view","args":{"uiLanguages":[],"user":"other"}}')!
	os.write_file(os.join_path(root, '.hashstack', 'personal-preferences.sqlite'), 'broken')!
	fallback := field(map_read(session, hints)!, 'presentation').as_map()
	assert 'settings' !in fallback
	assert str_field(fallback, 'locale') == 'en' && str_field(fallback, 'scheme') == 'system'
}

fn test_map_facets_isolate_approved_product_slots_per_viewer() {
	user := 'sha256:' + '1'.repeat(64)
	other := 'sha256:' + '2'.repeat(64)
	mut cards := []json2.Any{}
	for item in [
		['dispatch', user, 'api', 'map.view', 'vroom.read'],
		['inventory', user, 'component', 'map.view'],
		['rooms', user, 'product', 'map.view', 'vroom.read'],
		['dispatch', other, 'product', 'map.view', 'vroom.read'],
		['no-view', user, 'api', 'vroom.read'],
		['empty', user, 'product', 'map.view'],
		['', user, 'api', 'map.view', 'vroom.read'],
		['guest', '', 'api', 'map.view', 'vroom.read'],
	] {
		cards << json2.Any({
			'id':          json2.Any(item[0])
			'user':        json2.Any(item[1])
			'permissions': json2.Any(item[3..].map(json2.Any(it)))
			'nodes':       json2.Any([json2.Any({ 'kind': json2.Any(item[2]) })])
		})
	}
	mut page := map[string]json2.Any{}
	map_facets(user, cards, mut page)
	assert encode(field(page, 'facets')) == '{"vroom.components":["dispatch","inventory"],"vroom.rooms":["dispatch","rooms"]}'
	owner := str_field(page, 'slotOwner')
	parts := field(page, 'slotParts').as_map()
	assert parts.len == 3 && owner.len == 64
	part := str_field(parts, 'dispatch')
	assert part.len == 64 && part != str_field(parts, 'inventory') && part != owner
	assert owner != user[7..] && part != user[7..]
	map_facets(other, cards, mut page)
	assert encode(field(page, 'facets')) == '{"vroom.rooms":["dispatch"]}'
	assert str_field(page, 'slotOwner') != owner
	assert str_field(field(page, 'slotParts').as_map(), 'dispatch') != part
	map_facets(user, cards, mut page)
	assert str_field(page, 'slotOwner') == owner
	assert str_field(field(page, 'slotParts').as_map(), 'dispatch') == part
	map_facets('', cards, mut page)
	assert encode(page) == '{"facets":{}}'
	map_facets(user, [], mut page)
	assert encode(page) == '{"facets":{}}'
}

fn test_map_grouped_panes_recheck_cards_and_isolate_users() ! {
	base := os.join_path(os.temp_dir(), 'hs-groups-' + rand.uuid_v4())
	defer { os.rmdir_all(base) or {} }
	first := os.join_path(base, 'dispatch')
	second := os.join_path(base, 'returns')
	host := map_fixture(first, 'dispatch')!
	other := map_fixture(second, 'returns')!
	primary := map_source(first, host)!
	secondary := map_source(second, other)!
	session := MapSession{[primary, secondary]}
	get := parse_json('{"tool":"dashboard.read","args":{"view":"panes"}}')!.as_map()
	initial := session.handle(get)!
	assert field(initial.as_map(), 'revision').int() == 0
	put := '{"tool":"dashboard.save","args":{"view":"panes","revision":0,"edit":{"kind":"open","pane":"metric:returns:cases"}}}'
	saved := session.handle(parse_json(put)!.as_map())!
	assert encode(saved).contains('metric:returns:cases')
	reopened := MapSession{[map_source(first, host)!, map_source(second, other)!]}
	assert encode(reopened.handle(get)!) == encode(saved)
	if _ := session.handle(parse_json(put)!.as_map()) {
		assert false, 'Accepted an old pane revision'
	} else {
		assert err.msg() == 'Dashboard revision conflict'
	}
	viewer := MapSession{[primary, map_source(second, Host{ ...other, actor: 'viewer' })!]}
	assert !encode(viewer.handle(get)!).contains('returns')
	map_denied(viewer, put.replace('"revision":0', '"revision":1'))!
	map_denied(session, put.replace('"revision":0', '"revision":1').replace('returns', 'unlisted'))!
	map_denied(session, '{"tool":"dashboard.read","args":{"view":"panes","user":"someone"}}')!
	teammate := MapSession{[map_source(first, Host{ ...host, identify: teammate_identity })!,
		map_source(second, Host{ ...other, identify: teammate_identity })!]}
	assert encode(teammate.handle(get)!) == encode(initial)
	assert encode(session.handle(get)!) == encode(saved)
}

fn test_unavailable_personal_marks_leave_room_readable_and_do_not_expose_storage() ! {
	root := os.join_path(os.temp_dir(), 'hs-unavailable-marks-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	host := map_fixture(root, 'dispatch')!
	reader := Host{ ...host, user: map_identity()!.principal()! }
	h := load_harness(root, '')!
	room := parse_json('{"title":"Queue","id":"112a3936-3521-4f12-95e1-3f1d72007169"}')!
	path := os.join_path(root, '.hashstack', 'readmarks.sqlite')
	os.write_file(path, 'private storage failure')!
	rows := h.viewer_rooms(reader, [room])
	assert rows.len == 1
	assert encode(rows[0]) == encode(parse_json('{"title":"Queue","id":"112a3936-3521-4f12-95e1-3f1d72007169","readStatusUnavailable":true}')!)
	assert 'readStatusUnavailable' !in room.as_map()
	assert os.read_file(path)! == 'private storage failure'
}

fn test_dashboard_shortcuts_are_personal_atomic_and_do_not_echo_arguments() ! {
	root := os.join_path(os.temp_dir(), 'hs-shortcuts-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	host := map_fixture(root, 'dispatch')!
	source := map_source(root, host)!
	session := MapSession{[source]}
	peer := MapSession{[map_source(root, Host{...host, identify:teammate_identity})!]}
	viewer := MapSession{[map_source(root, Host{...host, actor:'viewer'})!]}
	get := '{"tool":"dashboard.read","args":{"view":"shortcuts"}}'
	save := '{"tool":"dashboard.save","args":{"view":"shortcuts","revision":1,"command":"vroom.dashboard.chat","key":"c"}}'
	read := parse_json(get)!.as_map()
	first := session.handle(read)!
	assert field(first.as_map(), 'revision').int() == 0
	assert field(first.as_map(), 'actions').as_array().len == 15
	assert field(first.as_map(), 'other').str() == 'Ctrl+Shift+K'
	initial := '{"tool":"preferences.save","args":{"key":"pi.commands.keys","version":1,"revision":0,"value":{"my.plugin":{"add":[{"key":"mod+7","args":{"tab":"private-marker"}}]}}}}'
	session.handle(parse_json(initial)!.as_map())!
	answer := session.handle(parse_json(save)!.as_map())!
	assert !encode(answer).contains('private-marker') && !encode(answer).contains('my.plugin')
	assert encode(answer).contains('"key":"c"')
	assert encode(session.handle(read)!) == encode(answer)
	assert encode(peer.handle(read)!) == encode(first)
	assert !encode(map_read(session,'{}')!).contains('private-marker')
	map_denied(session, save)!
	map_denied(viewer, get)!
	map_denied(viewer, save)!
	next := save.replace('"revision":1','"revision":2')
	for denied in [
		next.replace('dashboard.chat','dashboard.zoom'),
		next.replace('"key":"c"', '"key":"ctrl+k"'),
		next.replace('"key":"c"', '"key":false'),
		next.replace('"key":"c"', '"key":"c","user":"another"'),
		next.replace('dashboard.chat','dashboard.delete'),
		next.replace('vroom.dashboard.chat','my.plugin'),
		next.replace('"revision":2','"revision":2.5'),
	] { map_denied(session,denied)! }
	assert encode(session.handle(read)!) == encode(answer)
	reset := session.handle(parse_json(next.replace('"key":"c"', '"key":""'))!.as_map())!
	assert !encode(reset).contains('"key":"c"')
	mine := session.handle(parse_json('{"tool":"preferences.read","args":{"key":"pi.commands.keys"}}')!.as_map())!
	assert encode(mine).contains('private-marker') && !encode(mine).contains('dashboard.chat')
}
