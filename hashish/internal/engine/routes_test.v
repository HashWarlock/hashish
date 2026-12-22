module engine

import hashish.internal.auth { Identity }
import hashish.internal.catalog { init_catalog }
import hashish.internal.model { encode, field, parse_json, str_field, strings_any }
import hashish.internal.storage { local, read_object, replace_text, write_new }
import hashish.internal.telemetry { RunTrace, audit_report }
import json2
import os
import rand

fn route_identity() !Identity {
	return Identity{'https://example.invalid', 'route-user'}
}

// Use the built-in record reader so the full graph, including evidence binding
// and the recorded-steps exit rule, runs without installing any workers.
fn route_fixture() !string {
	root := os.join_path(os.temp_dir(), 'hs-routes-' + rand.uuid_v4())
	init_catalog(root, {
		'seed': os.join_path(@VMODROOT, 'examples', 'dispatch.seed.json')
	})!
	mut policy := read_object(os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json'))!
	user := route_identity()!.principal()!
	policy['principals'] = json2.Any({
		user: json2.Any({
			'agents': json2.Any(strings_any(['orchestrator']))
			'audit':  false
		})
	})
	mut spec := field(field(policy, 'workflows').as_map(), 'inspect').as_map().clone()
	spec['edges'] = parse_json('[
		{"id":"fetch-route","from":"request","to":"fetch","message":{"id":"request.query"},
			"when":{"field":"query","op":"equals","value":"product:dispatch"}},
		{"id":"other-route","from":"request","to":"alternate","message":{"id":"request.query"},
			"default":true}
	]')!
	mut nodes := []json2.Any{}
	for entry in field(spec, 'nodes').as_array() {
		mut node := entry.as_map().clone()
		match str_field(node, 'id') {
			'fetch' {
				node['needs'] = strings_any(['request', 'check'])
				node['args'] = parse_json('{"id":"request.query"}')!
				nodes << json2.Any(node.clone())
				node['id'] = 'alternate'
			}
			'result' {
				node['needs'] = strings_any(['fetch', 'alternate'])
				mut fields := field(node, 'fields').as_map().clone()
				for key, item in fields {
					path := str_field(item.as_map(), 'path')
					if !path.starts_with('fetch.') { continue }
					fields[key] = json2.Any({
						'paths': json2.Any(strings_any([path, path.replace('fetch.', 'alternate.')]))
						'type':  field(item.as_map(), 'type')
					})
				}
				node['fields'] = fields
			}
			else {}
		}
		nodes << json2.Any(node)
	}
	spec['nodes'] = nodes
	policy['workflows'] = json2.Any({
		'inspect': json2.Any(spec)
	})
	write_new(local(root, 'harness.json')!, encode(policy))!
	return root
}

fn route_host(root string) !Host {
	pin := str_field(review_policy(root, '')!.as_map(), 'approvalDigest')
	return Host{ actor: 'orchestrator', identify: route_identity, approval: pin }
}

fn route_request(query string) Operation {
	return Operation{
		action:  'cli.run'
		request: {
			'workflow': json2.Any('inspect')
			'args':     json2.Any({
				'query': json2.Any(query)
			})
		}
	}
}

fn test_routes_select_one_reader_and_pin_the_predicate() ! {
	root := route_fixture()!
	defer { os.rmdir_all(root) or {} }
	path := local(root, 'harness.json')!
	original := os.read_file(path)!
	first := route_host(root)!
	request := route_request('product:dispatch')
	for target in ['fetch', 'alternate'] {
		if target == 'alternate' {
			replace_text(path, original.replace('"value":"product:dispatch"', '"value":"never"'))!
			if _ := first.call(root, request) {
				assert false, 'A changed predicate used a stale approval'
			} else {
				assert err.msg().contains('Unapproved policy')
			}
		}
		host := route_host(root)!
		result := host.call(root, request)!.as_map()
		assert str_field(field(result, 'output').as_map(), 'id') == 'product:dispatch'
		trace := str_field(result, 'traceId')
		report := audit_report(root, '', trace, 100)!
		assert !encode(report).contains('product:dispatch')
		events := field(report.as_map(), 'events').as_array()
		deliveries := events.filter(str_field(it.as_map(), 'action') == 'edge.delivered')
		assert deliveries.len == 1
		edge := if target == 'fetch' { 'fetch-route' } else { 'other-route' }
		assert str_field(deliveries[0].as_map(), 'node') == edge
		readers := events.filter(str_field(it.as_map(), 'action') == 'skill.read')
		assert readers.map(str_field(it.as_map(), 'node')) == [target, target]
		assert events.any(str_field(it.as_map(), 'action') == 'rule.cisa.recorded-steps'
			&& str_field(it.as_map(), 'outcome') == 'success')
	}
}

fn test_routes_stop_before_delivery_on_missing_match_or_denial() ! {
	root := route_fixture()!
	defer { os.rmdir_all(root) or {} }
	path := local(root, 'harness.json')!
	original := os.read_file(path)!
	// A rejected input would otherwise match the default. It cannot even
	// produce a message for the alternate reader.
	if _ := route_host(root)!.call(root, route_request('https://example.org/?access_token=sensitive-route')) {
		assert false
	} else {
		assert err.msg().contains('ietf.protected-query')
	}
	denied := encode(audit_report(root, '', '', 100)!)
	assert !denied.contains('sensitive-route')
	assert !denied.contains('"action":"edge.')
	for mutation in [
		['"default":true', '"when":{"field":"query","op":"equals","value":"other"}',
			'directive:ownership', ''],
		['"minEvidence":1', '"minEvidence":50', 'product:dispatch', 'stopped at check'],
		['"deny":["catalog.review"', '"deny":["context.get","catalog.review"', 'product:dispatch',
			'denied by'],
	] {
		changed := original.replace(mutation[0], mutation[1])
		assert changed != original
		replace_text(path, changed)!
		host := route_host(root)!
		if _ := host.call(root, route_request(mutation[2])) {
			assert false, mutation[0]
		} else {
			assert mutation[3] == '' || err.msg().contains(mutation[3]), err.msg()
		}
	}
	events := field(audit_report(root, '', '', 200)!.as_map(), 'events').as_array()
	assert events.any(str_field(it.as_map(), 'action') == 'edge.failed'
		&& str_field(it.as_map(), 'node') == 'request')
	assert !events.any(str_field(it.as_map(), 'action') in ['skill.read', 'edge.delivered',
		'node.output'])
}

fn test_denied_reader_and_failed_exit_never_retry_the_default() ! {
	root := route_fixture()!
	defer { os.rmdir_all(root) or {} }
	path := local(root, 'harness.json')!
	original := os.read_file(path)!
	pack := local(root, 'security/packs/department.json')!
	os.mkdir_all(os.dir(pack))!
	example := encode(read_object(os.join_path(@VMODROOT, 'examples', 'harness', 'department.json'))!)
	write_new(pack, example.replace('"output"', '"agent"').replace('released-record', 'verified-record')
		.replace('"page"', '"chunk"').replace('1024', '1'))!
	for mutation in [
		['"builtin:ietf"', '"builtin:ietf","local:department"', 'department.page-limit denied'],
		['"op":"atLeast","value":1', '"op":"atLeast","value":99999999', 'stopped at finish'],
	] {
		replace_text(path, original.replace(mutation[0], mutation[1]))!
		host := route_host(root)!
		if _ := host.call(root, route_request('product:dispatch')) {
			assert false, 'Released a failed branch'
		} else {
			assert err.msg().contains(mutation[2]), err.msg()
		}
	}
	events := field(audit_report(root, '', '', 200)!.as_map(), 'events').as_array()
	assert events.filter(str_field(it.as_map(), 'action') == 'edge.delivered').len == 2
	assert !events.any(str_field(it.as_map(), 'node') in ['alternate', 'other-route'])
	assert !events.any(str_field(it.as_map(), 'action') == 'workflow.inspect'
		&& str_field(it.as_map(), 'outcome') == 'success')
}

fn test_waiting_message_is_bound_to_the_run_and_cannot_be_replayed() ! {
	root := route_fixture()!
	defer { os.rmdir_all(root) or {} }
	h := load_harness(root, '')!
	plan := h.plans['inspect']
	host := Host{
		actor:    'orchestrator'
		approval: h.broker.pin
		trace:    RunTrace{root, 'first', route_identity()!.principal()!}
	}
	mut run := WorkflowRun{ name: 'inspect', routes: plan.routes.start() }
	request := parse_json('{"query":"product:dispatch"}')!
	run.record(host, h.broker.pin, 'request', request)!
	assert run.inbox.keys() == ['fetch']
	assert !run.routes.ready('fetch', ['request', 'check'], false)
	run.record(host, h.broker.pin, 'briefing', json2.Any(true))!
	run.record(host, h.broker.pin, 'check', json2.Any(true))!
	node := plan.nodes.filter(str_field(it, 'id') == 'fetch')[0]
	results := {
		'request': parse_json('{"query":"substituted"}')!
	}
	other := Host{ ...host, trace: RunTrace{root, 'second', host.trace.user} }
	if _ := h.worker_arguments(other, node, results, mut run) {
		assert false, 'Accepted a message from another trace'
	}
	mut wrong := node.clone()
	wrong['agent'] = 'guard'
	if _ := h.worker_arguments(host, wrong, results, mut run) {
		assert false, 'Delivered to an agent without the skill'
	}
	args := h.worker_arguments(host, node, results, mut run)!
	assert encode(args) == '{"id":"product:dispatch"}'
	assert run.inbox.len == 0
	if _ := h.worker_arguments(host, node, results, mut run) {
		assert false, 'Fell back to the raw binding after consuming the message'
	}
	events := field(audit_report(root, '', '', 50)!.as_map(), 'events').as_array()
	assert events.filter(str_field(it.as_map(), 'action') == 'edge.delivered').len == 1
	assert events.any(str_field(it.as_map(), 'action') == 'edge.denied')
	assert events.filter(str_field(it.as_map(), 'action') == 'edge.failed').len == 2
}

fn test_mcp_callers_cannot_choose_an_edge_or_override_the_inbox() ! {
	root := route_fixture()!
	defer { os.rmdir_all(root) or {} }
	mut server := new_mcp_session(root, route_host(root)!)!
	server.protocol.respond('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}',
		server) or { assert false }
	for extra in [',"edge":"other-route"', ',"message":{"id":"other"}', ''] {
		call := '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"workflow.inspect","arguments":{"query":"product:dispatch"${extra}}}}'
		reply := server.protocol.respond(call, server) or { return error('Missing MCP response') }
		assert reply.contains('"isError":true') == (extra != '')
		assert reply.contains('completed') == (extra == '')
	}
	events := field(audit_report(root, '', '', 120)!.as_map(), 'events').as_array()
	delivered := events.filter(str_field(it.as_map(), 'action') == 'edge.delivered')
	assert delivered.map(str_field(it.as_map(), 'node')) == ['fetch-route']
}
