module engine

import hashish.internal.auth { Identity }
import hashish.internal.broker { new_broker, supported_steps }
import hashish.internal.catalog { Catalog, init_catalog, load_catalog, sync }
import hashish.internal.mcp
import hashish.internal.memory { memory_tool }
import hashish.internal.model { Graph, digest, encode, field, parse_json, pretty, str_field, string_list, strings_any, valid_principal }
import hashish.internal.security { SecurityAgent }
import hashish.internal.storage { connect_sqlite, local, object_from, read_object, replace_text, write_new }
import hashish.internal.telemetry { RunTrace, audit_report }
import hashish.internal.workflow { Plan }
import json2
import os
import rand
import time

fn harness_example(name string) !map[string]json2.Any {
	return read_object(os.join_path(@VMODROOT, 'examples', 'harness', name + '.json'))!
}

fn sample_identity() !Identity {
	return Identity{'https://example.invalid', 'sample-user'}
}

fn sample_principals() !json2.Any {
	account := sample_identity()!.principal()!
	return json2.Any({
		account: json2.Any({
			'agents': json2.Any(strings_any(['analyst', 'orchestrator']))
			'audit':  json2.Any(false)
		})
	})
}

fn harness_fixture() !string {
	root := os.join_path(os.temp_dir(), 'hs-harness-' + rand.uuid_v4())
	init_catalog(root, {
		'seed': os.join_path(@VMODROOT, 'examples', 'dispatch.seed.json')
	})!
	mut policy := harness_example('dispatch')!
	policy['principals'] = sample_principals()!
	write_new(local(root, 'harness.json')!, pretty(policy))!
	return root
}

fn test_broker_denies_drift_bad_identity_and_malformed_registry() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	policy := harness_example('dispatch')!
	approval := str_field(review_policy(root, '')!.as_map(), 'approvalDigest')
	assert approval.starts_with('sha256:')
	h := approved_harness(root, '', 'orchestrator', approval, true)!
	for name, _ in h.broker.skills { h.broker.authorize('orchestrator', name)! }
	if _ := h.broker.authorize('unknown', 'decide') {
		assert false
	}
	if _ := approved_harness(root, '', 'orchestrator', '', false) {
		assert false
	}
	if _ := approved_harness(root, '', 'unknown', approval, false) {
		assert false
	}
	if _ := h.broker.authorize('analyst', 'decide') {
		assert false
	}
	if _ := h.broker.authorize('orchestrator', 'shell') {
		assert false
	}
	mut c := load_catalog(root)!
	c.prepare()!
	for item in ['{"productId":"another"}', '{"tools":["context.query"]}', '{"tools":["shell"]}',
		'{"agents":{"orchestrator":["unknown"]}}', '{"agents":{"analyst":[]}}',
		'{"productManagement":[]}', '{"toolchains":[]}', '{"mcps":["unknown"]}',
		'{"skills":{"x":{"description":"invalid","steps":[]}}}', '{"badKey":true}',
		'{"directives":[{"id":"bad","standard":"demo","statement":"check","requires":["bad.path"],"deny":[],"denyIfMissing":[]}]}'] {
		mut invalid := policy.clone()
		for key, value in object_from(item, 'test')! { invalid[key] = value }
		if _ := new_broker(c, invalid) {
			assert false, 'Accepted ${item}'
		}
	}
	mut changed := policy.clone()
	changed['mcps'] = []json2.Any{}
	replace_text(local(root, 'harness.json')!, pretty(changed))!
	if _ := approved_harness(root, '', 'analyst', approval, false) {
		assert false
	}
	next := str_field(review_policy(root, '')!.as_map(), 'approvalDigest')
	if _ := approved_harness(root, '', 'analyst', next, true) {
		assert false
	}
	approved_harness(root, '', 'analyst', next, false)!
	mut revised := c.standards.clone()
	revised['philosophy'] = strings_any(['Revised policy'])
	assert new_broker(Catalog{ ...c, standards: revised }, changed)!.pin != next
}

fn test_directives_gate_master_and_composed_tools() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	mut c := load_catalog(root)!
	c.prepare()!
	mut policy := harness_example('dispatch')!
	policy['directives'] = parse_json('[{"id":"owners","statement":"Ownership","standard":"Acme §1",
		"requires":["components.*.name"],"deny":["catalog.compare"],"denyIfMissing":["case.decide"]}]')!
	c.product['components'] = []json2.Any{}
	b := new_broker(c, policy)!
	assert b.controls.nodes.filter(it.kind == 'rule').len == 2
	for name in ['outcome', 'compare', 'decide'] {
		b.authorize('orchestrator', name) or {
			assert err.msg().contains('denied by')
			continue
		}
		assert false
	}
	assert !encode(b.contract('orchestrator')).contains('"name":"outcome"')
	assert supported_steps(['catalog.review', 'catalog.publish'])
	assert !supported_steps(['catalog.publish'])
	assert !supported_steps(['catalog.compare', 'catalog.publish'])
}

fn test_orchestrator_offline_journey_and_visibility() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	h := load_harness(root, '')!
	master := Host{ actor: 'orchestrator', approval: h.broker.pin, trace: RunTrace{root, rand.uuid_v4(), 'anonymous'} }
	analyst := Host{ actor: 'analyst', approval: h.broker.pin, trace: RunTrace{root, rand.uuid_v4(), 'anonymous'} }
	mut args := field(harness_example('compare')!, 'args').as_map()
	report := h.invoke(analyst, 'compare', args)!
	assert field(report.as_map(), 'updates').as_array().len == 1
	args['query'] = 'delivery exceptions'
	args['kind'] = 'outcome'
	packet := h.invoke(analyst, 'outcome', args)!
	assert encode(packet).contains('service-directory')
	assert encode(packet).contains('"kind":"update"')
	assert h.invoke(analyst, 'find', {
		'query': json2.Any('delivery exceptions')
		'kind':  'outcome'
	})!.as_array().len == 0
	mut invalid := field(harness_example('open')!, 'args').as_map()
	invalid['links'] = strings_any(['person:missing'])
	if _ := h.invoke(master, 'case_open', invalid) {
		assert false
	}
	invalid.delete('links')
	invalid['actor'] = 'orchestrator'
	if _ := h.invoke(master, 'case_open', invalid) {
		assert false
	}
	if _ := h.invoke(analyst, 'case_open', invalid) {
		assert false
	}
	assert !os.exists(local(root, memory.lifecycle_database)!)
	for step in ['open', 'decide', 'close', 'record'] {
		request := harness_example(step)!
		h.invoke(master, str_field(request, 'skill'), field(request, 'args').as_map())!
	}
	sync(root)!
	after := master.open(root, false)!
	brief := after.invoke(master, 'brief', field(harness_example('brief')!, 'args').as_map())!
	assert encode(brief).contains('"status":"closed"')
	assert encode(brief).contains('memory:routing-verified')
	assert encode(brief).len <= 4096
	assert after.invoke(analyst, 'find', {
		'query': json2.Any('case:delivery-31')
		'kind':  'case'
	})!.as_array().len == 0
	if _ := after.invoke(analyst, 'read', {
		'id': json2.Any('case:delivery-31')
	}) {
		assert false
	}
	assert after.invoke(master, 'find', {
		'query': json2.Any('directive:ownership')
	})!.as_array().len == 1
}

fn test_mcp_uses_current_policy_without_legacy_fallback() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	h := load_harness(root, '')!
	host := Host{ actor: 'analyst', approval: h.broker.pin, identify: sample_identity }
	mut session := McpSession{ root: root, host: host }
	session.protocol.respond('{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}', session) or { assert false }
	list := '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'
	tools := session.protocol.respond(list, session) or { return error('Missing tools') }
	assert tools.contains('"name":"brief"')
	assert !tools.contains('case_open')
	for tool in ['memory_get', 'case_get', 'brief'] {
		call := '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"${tool}","arguments":{"query":"product:dispatch"}}}'
		result := session.protocol.respond(call, session) or { return error('No response') }
		assert result.contains('"isError":true') == (tool != 'brief')
	}
	mut policy := harness_example('dispatch')!
	policy['directives'] = []json2.Any{}
	replace_text(local(root, 'harness.json')!, pretty(policy))!
	reply := session.protocol.respond(list, session) or { return error('No response') }
	assert reply.contains('Unapproved policy')
}

fn missing_identity() !Identity {
	return error('Login required')
}

fn other_identity() !Identity {
	return Identity{'https://another.invalid', 'sample-user'}
}

fn workflow_host(root string, actor string) !Host {
	review := review_policy(root, '')!
	return Host{ actor: actor, identify: sample_identity, approval: str_field(review.as_map(), 'approvalDigest') }
}

fn inspection(query string) Operation {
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

fn test_workflow_success_telemetry_and_mcp() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	host := workflow_host(root, 'orchestrator')!
	principal := sample_identity()!.principal()!
	result := host.call(root, inspection('product:dispatch'))!.as_map()
	assert str_field(result, 'status') == 'completed'
	output := field(result, 'output').as_map()
	assert str_field(output, 'id') == 'product:dispatch'
	assert field(output, 'approved').bool()
	assert 'briefing' !in output
	assert str_field(parse_json(str_field(output, 'page'))!.as_map(), 'id') == 'dispatch'
	trace := str_field(result, 'traceId')
	assert trace.len > 0
	report := host.call(root, Operation{ action: 'cli.activity', filter_trace: trace, limit: 500 })!
	events := field(report.as_map(), 'events').as_array()
	assert events.filter(str_field(it.as_map(), 'action').starts_with('rule.')).len > 0
	assert events.any(str_field(it.as_map(), 'action') == 'policy.' + host.approval)
	steps := events.filter(str_field(it.as_map(), 'action').all_before('.') in ['cli', 'workflow', 'skill', 'node'])
	assert steps.len == 16
	assert events.any(str_field(it.as_map(), 'action') == 'broker.admission')
	completed_tools := events.filter(str_field(it.as_map(), 'action').starts_with('tool.')
		&& str_field(it.as_map(), 'outcome') == 'success')
	assert completed_tools.map(str_field(it.as_map(), 'action')) == ['tool.context.get', 'tool.context.build']
	assert completed_tools.map(str_field(it.as_map(), 'node')) == ['fetch', 'briefing']
	assert events.all(str_field(it.as_map(), 'user') == principal)
	assert steps.filter(str_field(it.as_map(), 'outcome') == 'success').map(str_field(it.as_map(), 'node')) == ['',
		'', 'finish', 'result', 'fetch', 'check', 'briefing', 'request']
	assert events.any(str_field(it.as_map(), 'agent') == 'guard')
	assert !encode(report).contains('product:dispatch')
	assert !encode(report).contains('sample-user')
	assert !encode(report).contains('https://example.invalid')
	assert !encode(report).contains('Dispatch')
	mut server := McpSession{ root: root, host: Host{ ...host, user: principal }, protocol: mcp.Session{ initialized: true } }
	tools := server.protocol.respond('{"id":1,"jsonrpc":"2.0","method":"tools/list"}', server) or { return error('No response') }
	assert tools.contains('workflow.inspect')
	call := server.protocol.respond('{"id":2,"jsonrpc":"2.0","method":"tools/call","params":{"name":"workflow.inspect","arguments":{"query":"product:dispatch"}}}', server) or { return error('No response') }
	assert call.contains('completed')
	assert call.contains('traceId')
}

fn test_workflow_stops_before_unauthorized_or_invalid_steps() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	master := workflow_host(root, 'orchestrator')!
	analyst := workflow_host(root, 'analyst')!
	if _ := analyst.call(root, inspection('Dispatch')) {
		assert false
	}
	assert !encode(analyst.call(root, Operation{ action: 'cli.skills' })!).contains('workflow.inspect')
	bad := Operation{ action: 'cli.run', request: object_from('{"workflow":"inspect","args":{"query":2,"extra":"private"}}', 'test')! }
	if _ := master.call(root, bad) {
		assert false
	} else {
		assert err.msg().contains('stopped at request')
	}
	if _ := master.call(root, inspection('private-no-match-xyz')) {
		assert false
	} else {
		assert err.msg().contains('stopped at briefing')
	}
	report := audit_report(root, '', '', 100)!
	assert !encode(report).contains('private')
	assert !encode(report).contains('"node":"fetch"')
	assert field(report.as_map(), 'events').as_array().any(str_field(it.as_map(), 'agent') == 'guard' && str_field(it.as_map(), 'outcome') == 'denied')
	// Each edited contract needs a new operator approval, even if only the
	// expected type or the final success condition changes.
	path := local(root, 'harness.json')!
	registry := encode(read_object(path)!)
	for replacement in [
		['"path":"fetch.chunk","type":"string"', '"path":"fetch.chunk","type":"array"',
			'stopped at result'],
		['"path":"fetch.chunk"', '"path":"fetch.missing"', 'stopped at result'],
		['"op":"atLeast","value":1', '"op":"atLeast","value":99999999', 'stopped at finish'],
		['"deny":["catalog.review"', '"deny":["context.get","catalog.review"', 'denied by'],
		['"people.productOwner.id"', '"classification.vendor"', 'stopped at check'],
	] {
		mutated := registry.replace(replacement[0], replacement[1])
		assert mutated != registry
		replace_text(path, mutated)!
		if _ := master.call(root, inspection('product:dispatch')) {
			assert false
		}
		next := workflow_host(root, 'orchestrator')!
		if _ := next.call(root, inspection('product:dispatch')) {
			assert false
		} else {
			assert err.msg().contains(replacement[2]), err.msg()
		}
	}
}

fn test_issuer_binding_audit_scope_and_write_attribution() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	master := workflow_host(root, 'orchestrator')!
	user := sample_identity()!.principal()!
	second := other_identity()!.principal()!
	assert user != second
	open := Operation{ action: 'cli.run', request: harness_example('open')! }
	for invalid in [Host{ ...master, identify: missing_identity },
		Host{ ...master, identify: other_identity }, Host{ ...master, user: second },
		Host{ ...master, actor: 'steward' }] {
		if _ := invalid.call(root, open) {
			assert false
		}
	}
	assert !os.exists(local(root, memory.lifecycle_database)!)
	master.call(root, open)!
	record := memory_tool(root, 'dispatch', 'test', 'case.get', {
		'id': json2.Any('delivery-31')
	})!
	assert encode(record).contains('orchestrator@' + user)
	report := master.call(root, Operation{ action: 'cli.activity', limit: 100 })!
	assert field(report.as_map(), 'events').as_array().all(str_field(it.as_map(), 'user') == user)
	if _ := master.call(root, Operation{ action: 'cli.activity', limit: 100, filter_user: second }) {
		assert false
	}
	path := local(root, 'harness.json')!
	replace_text(path, encode(read_object(path)!).replace('"audit":false', '"audit":true'))!
	auditor := workflow_host(root, 'analyst')!
	all := auditor.call(root, Operation{ action: 'cli.activity', limit: 100 })!
	assert encode(all).contains(second)
	assert encode(all).contains('anonymous')
	if _ := auditor.call(root, Operation{ action: 'cli.run', request: object_from('{"skill":"comment","args":{"id":"delivery-31","message":"hidden-value"}}', 'test')! }) {
		assert false
	}
	if _ := auditor.call(root, Operation{ action: 'cli.run', request: object_from('{"skill":"my-private-input","args":{}}', 'test')! }) {
		assert false
	}
	log := encode(audit_report(root, '', '', 100)!)
	assert !log.contains('hidden-value')
	assert !log.contains('my-private-input')
}

fn test_writes_require_a_working_audit_log() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	host := workflow_host(root, 'orchestrator')!
	os.mkdir_all(local(root, telemetry.audit_database)!)!
	if _ := host.call(root, Operation{ action: 'cli.run', request: harness_example('open')! }) {
		assert false
	}
	assert !os.exists(local(root, memory.lifecycle_database)!)
}

fn test_workflow_only_principal_cannot_call_master_skills_directly() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	path := local(root, 'harness.json')!
	mut policy := read_object(path)!
	key := sample_identity()!.principal()!
	policy['principals'] = json2.Any({
		key: json2.Any({
			'agents':       json2.Any(strings_any(['orchestrator']))
			'audit':        json2.Any(false)
			'workflowOnly': json2.Any(true)
		})
	})
	replace_text(path, pretty(policy))!
	master := workflow_host(root, 'orchestrator')!
	contract := master.call(root, Operation{ action: 'cli.skills' })!
	tools := field(contract.as_map(), 'tools').as_array()
	assert tools.len == 1 && str_field(tools[0].as_map(), 'name') == 'workflow.inspect'
	if _ := master.call(root, Operation{ action: 'cli.run', request: harness_example('open')! }) {
		assert false
	}
	assert !os.exists(local(root, memory.lifecycle_database)!)
	result := master.call(root, inspection('product:dispatch'))!
	assert str_field(result.as_map(), 'status') == 'completed'
}

fn test_security_agent_builds_scoped_rules_and_linked_standards() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	h := load_harness(root, '')!
	graph := h.view('analyst', Graph{})!
	assert graph.nodes.filter(it.kind == 'standard').len == 5
	assert graph.nodes.filter(it.kind == 'outcome').len == 6
	assert graph.edges.any(it.from == 'standard:nist' && it.to == 'control:nist/si-15')
	assert graph.edges.any(it.from == 'control:nist/si-15' && it.to == 'rule:outcome/nist.release-page')
	assert graph.edges.any(it.from == 'rule:outcome/nist.release-page' && it.to == 'outcome:inspect/result')
	assert graph.edges.all(it.from != 'rule:outcome/nist.release-page' || it.to != 'outcome:inspect/request')
	assert h.security.manifests.len == 6
	for node in h.plans['inspect'].nodes {
		key := str_field(node, 'id')
		report := review_rules(root, '', 'inspect', key)!.as_map()
		assert str_field(report, 'securityAgent') == 'guard'
		assert str_field(report, 'outcome') == str_field(node, 'outcome')
		assert field(report, 'rules').as_array().len > 0
		assert str_field(report, 'approvalDigest') == h.broker.pin
		assert valid_principal(str_field(report, 'rulesetDigest'))
		assert digest(report) == digest(review_rules(root, '', 'inspect', key)!)
	}
	if _ := review_rules(root, '', 'inspect', 'missing') { assert false }
	if _ := review_rules(root, '', 'inspect/result', 'id') { assert false }
}

fn test_local_pack_is_additive_pinned_and_enforced_on_cli_and_mcp() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	original := workflow_host(root, 'orchestrator')!
	path := local(root, 'harness.json')!
	pack := local(root, 'security/packs/department.json')!
	os.mkdir_all(os.dir(pack))!
	example := pretty(harness_example('department')!)
	write_new(pack, example)!
	registry := encode(read_object(path)!).replace('"builtin:ietf"', '"builtin:ietf","local:department"')
	replace_text(path, registry)!
	host := workflow_host(root, 'orchestrator')!
	assert host.approval != original.approval
	rules := review_rules(root, '', 'inspect', 'result')!
	assert encode(rules).contains('department.page-limit')
	assert encode(rules).contains('nist.release-page')
	assert !encode(review_rules(root, '', 'inspect', 'request')!).contains('department.page-limit')
	replace_text(pack, example.replace('1024', '1'))!
	if _ := host.call(root, inspection('product:dispatch')) {
		assert false
	} else {
		assert err.msg().contains('Unapproved policy')
	}
	updated := workflow_host(root, 'orchestrator')!
	assert updated.approval != host.approval
	assert str_field(rules.as_map(), 'rulesetDigest') != str_field(review_rules(root, '', 'inspect', 'result')!.as_map(), 'rulesetDigest')
	if _ := updated.call(root, inspection('product:dispatch')) {
		assert false
	} else {
		assert err.msg().contains('department.page-limit')
		assert !err.msg().contains('product:dispatch')
	}
	mut server := McpSession{ root: root, host: updated, protocol: mcp.Session{ initialized: true } }
	msg := server.protocol.respond('{"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"workflow.inspect","arguments":{"query":"product:dispatch"}}}', server) or { return error('No reply') }
	assert msg.contains('"isError":true')
	assert msg.contains('department.page-limit')
	assert !msg.contains('product:dispatch')
	events := field(audit_report(root, '', '', 150)!.as_map(), 'events').as_array()
	assert events.filter(str_field(it.as_map(), 'action') == 'rule.department.page-limit'
		&& str_field(it.as_map(), 'outcome') == 'denied' && str_field(it.as_map(), 'agent') == 'guard').len == 2
	assert !events.any(str_field(it.as_map(), 'node') == 'finish')
	replace_text(pack, example.replace('1024', '8192'))!
	assert str_field(workflow_host(root, 'orchestrator')!.call(root, inspection('product:dispatch'))!.as_map(), 'status') == 'completed'
}

fn test_unmapped_and_malformed_standards_are_rejected_before_execution() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	path := local(root, 'harness.json')!
	original := encode(read_object(path)!)
	for change in [
		['"builtin:ietf"', '"builtin:nist"'],
		['"builtin:ietf"', '"local:../outside"'],
		['"builtin:ietf"', '"local:nist"'],
		['"builtin:ietf"', '"local:unknown"'],
		['"builtin:ietf"', '"builtin:missing"'],
		['"validated-query"', '"unknown"'],
		['"outcome":"released-record",', ''],
	] {
		changed := original.replace(change[0], change[1])
		assert changed != original
		replace_text(path, changed)!
		if _ := review_policy(root, '') { assert false, change.str() }
	}
	replace_text(path, original.replace('"builtin:ietf"', '"local:department"'))!
	pack := local(root, 'security/packs/department.json')!
	os.mkdir_all(os.dir(pack))!
	example := encode(harness_example('department')!)
	for change in [
		['"department"', '"changed"'],
		['"format":1', '"format":2'],
		['https://', 'file://'],
		['"maxBytes"', '"shell"'],
		['"page"', '"..secret"'],
		['"released-record"', '"no-match"'],
		['1024', '0'],
		['"check":', '"command":"unsafe","check":'],
	] {
		changed := example.replace(change[0], change[1])
		assert changed != example
		replace_text(pack, changed)!
		if _ := review_policy(root, '') { assert false, change.str() }
	}
	$if !windows {
		replace_text(path, original.replace('"builtin:ietf"', '"local:link"'))!
		os.symlink(pack, local(root, 'security/packs/link.json')!)!
		if _ := review_policy(root, '') { assert false }
	}
}

fn test_security_stops_substitution_credentials_and_incomplete_audit() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	path := local(root, 'harness.json')!
	original := encode(read_object(path)!)
	// Keep a valid query and normal evidence, then substitute the source string
	// for the page. Both pass the output type check but only one is the page read.
	replace_text(path, original.replace('"fetch.chunk"', '"fetch.source"'))!
	if _ := workflow_host(root, 'orchestrator')!.call(root, inspection('product:dispatch')) {
		assert false
	} else {
		assert err.msg().contains('nist.release-page'), err.msg()
	}
	// Request an actual alternate record while presenting evidence for the first.
	replace_text(path, original.replace('"briefing.evidence.0.hash"', '"briefing.evidence.1.hash"'))!
	if _ := workflow_host(root, 'orchestrator')!.call(root, inspection('product:dispatch')) {
		assert false
	} else {
		assert err.msg().contains('nist.bound-record'), err.msg()
	}
	replace_text(path, original)!
	master := workflow_host(root, 'orchestrator')!
	if _ := master.call(root, inspection('https://example.org/?access_token=sensitive-input')) {
		assert false
	} else {
		assert err.msg().contains('ietf.protected-query')
		assert !err.msg().contains('sensitive-input')
	}
	assert !encode(audit_report(root, '', '', 150)!).contains('sensitive-input')
	mut db := connect_sqlite(local(root, telemetry.audit_database)!, storage.sqlite_read_write_create)!
	defer { db.close() }
	db.exec("CREATE TRIGGER drop_success AFTER INSERT ON activity WHEN NEW.action = 'node.output'
		AND NEW.outcome = 'success' BEGIN DELETE FROM activity WHERE seq = NEW.seq; END")!
	if _ := master.call(root, inspection('product:dispatch')) {
		assert false
	} else {
		assert err.msg().contains('cisa.recorded-steps'), err.msg()
	}
}

fn test_changing_declared_outcome_selects_only_the_matching_rules() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	path := local(root, 'harness.json')!
	pack := local(root, 'security/packs/department.json')!
	os.mkdir_all(os.dir(pack))!
	write_new(pack, encode(harness_example('department')!).replace('released-record', 'internal-record'))!
	registry := encode(read_object(path)!).replace('"builtin:ietf"', '"builtin:ietf","local:department"')
	replace_text(path, registry.replace('"released-record"', '"internal-record"'))!
	review := review_policy(root, '')!.as_map()
	inactive := string_list(review, 'inactiveRules')
	assert 'nist.release-page' in inactive
	assert 'nist.bound-record' !in inactive
	report := review_rules(root, '', 'inspect', 'result')!.as_map()
	assert str_field(report, 'outcome') == 'internal-record'
	rules := field(report, 'rules').as_array()
	assert rules.len == 1
	assert str_field(rules.first().as_map(), 'id') == 'department.page-limit'
}

fn test_security_gate_requires_assigned_agent_and_real_evidence_array() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	h := load_harness(root, '')!
	mut gate := h.plans['inspect'].nodes[2].clone()
	gate['minEvidence'] = 0
	empty := parse_json('{"evidence":[]}')!
	assert field(h.security_gate(gate, empty)!.as_map(), 'approved').bool()
	for raw in ['null', '{}', '{"evidence":{}}', '{"evidence":false}'] {
		if _ := h.security_gate(gate, parse_json(raw)!) {
			assert false, raw
		}
	}
	gate['minEvidence'] = 1
	if _ := h.security_gate(gate, empty) {
		assert false
	}
	gate['minEvidence'] = 0
	gate['agent'] = h.broker.master
	if _ := h.security_gate(gate, empty) {
		assert false
	}
}

fn test_runtime_refuses_incomplete_or_reordered_plans() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	h := load_harness(root, '')!
	host := workflow_host(root, 'orchestrator')!
	user := sample_identity()!.principal()!
	plan := h.plans['inspect'].nodes
	mut swapped := plan.clone()
	swapped[2], swapped[3] = swapped[3], swapped[2]
	for i, broken in [plan[..0], plan[..5], swapped] {
		invalid := Harness{ ...h, plans: {
			'inspect': Plan{ ...h.plans['inspect'], nodes: broken }
		} }
		trace := RunTrace{root, 'incomplete-${i}', user}
		if _ := invalid.run_workflow(Host{ ...host, trace: trace }, 'inspect', {
			'query': json2.Any('product:dispatch')
		}) {
			assert false, 'Incomplete plan released output'
		}
		events := field(audit_report(root, user, trace.id, 50)!.as_map(), 'events').as_array()
		assert str_field(events.first().as_map(), 'action') == 'workflow.inspect'
		assert str_field(events.first().as_map(), 'outcome') == 'denied'
	}
}

fn test_security_role_drift_blocks_discovery_and_execution() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	h := load_harness(root, '')!
	host := workflow_host(root, 'orchestrator')!
	mismatched := Harness{ ...h, security: SecurityAgent{ ...h.security, id: host.actor } }
	assert !encode(mismatched.discovery(host.actor, true)).contains('workflow.inspect')
	trace := RunTrace{root, 'drift', sample_identity()!.principal()!}
	if _ := mismatched.run_workflow(Host{ ...host, trace: trace }, 'inspect', {'query': json2.Any('product:dispatch')}) {
		assert false
	} else {
		assert err.msg().contains('agent assignment')
	}
}

// Passing the caller-visible exit criteria still requires the exit's own rules.
fn test_terminal_rule_denial_withholds_output_and_workflow_success() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	path := local(root, 'harness.json')!
	file := local(root, 'security/packs/department.json')!
	os.mkdir_all(os.dir(file))!
	mut pack := harness_example('department')!
	mut control := field(pack, 'controls').as_array()[0].as_map().clone()
	control['rules'] = parse_json('[{"id":"stop","kind":"exit","outcome":"completed-run",
		"check":{"op":"equals","path":"$","value":false}}]')!
	pack['controls'] = [json2.Any(control)]
	write_new(file, pretty(pack))!
	replace_text(path, encode(read_object(path)!).replace('"builtin:ietf"', '"builtin:ietf","local:department"'))!
	master := workflow_host(root, 'orchestrator')!
	if _ := master.call(root, inspection('product:dispatch')) {
		assert false, 'Exit rule was bypassed'
	} else {
		assert err.msg().contains('department.stop denied')
		assert !err.msg().contains('product:dispatch')
	}
	events := field(audit_report(root, '', '', 100)!.as_map(), 'events').as_array()
	assert events.any(str_field(it.as_map(), 'node') == 'result' && str_field(it.as_map(), 'outcome') == 'success')
	assert events.any(str_field(it.as_map(), 'action') == 'rule.department.stop' && str_field(it.as_map(), 'outcome') == 'denied')
	assert !events.any(str_field(it.as_map(), 'action') == 'workflow.inspect' && str_field(it.as_map(), 'outcome') == 'success')
}

fn test_telemetry_uses_live_policy_and_applies_scope_before_aggregation() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	host := workflow_host(root, 'orchestrator')!
	other := other_identity()!.principal()!
	// A trace ID alone conveys no permission to view another user's work.
	timer := time.new_stopwatch()
	raw := RunTrace{root, 'known-trace', other}
	raw.event('analyst', 'tool.context.get', '', 'failure', timer)!
	query := Operation{ action: 'cli.telemetry', filter_trace: raw.id }
	hidden := host.call(root, query)!
	assert field(field(hidden.as_map(), 'summary').as_map(), 'events').int() == 0
	filtered := Operation{ ...query, filter_user: other }
	if _ := host.call(root, filtered) {
		assert false, 'Cross-user telemetry exposed without an audit grant'
	}
	path := local(root, 'harness.json')!
	original := encode(read_object(path)!)
	replace_text(path, original.replace('"audit":false', '"audit":true'))!
	auditor := workflow_host(root, 'analyst')!
	all := auditor.call(root, query)!
	assert encode(all) == encode(auditor.call(root, filtered)!)
	assert field(field(all.as_map(), 'summary').as_map(), 'failure').int() == 1
	assert !encode(all).contains(other)
	assert !encode(all).contains(raw.id)
	replace_text(path, original)!
	if _ := auditor.call(root, filtered) {
		assert false, 'Telemetry accepted an obsolete approval'
	}
}

fn access_change(action string, user string, name string) Operation {
	return Operation{
		action:  'access.' + action
		request: {
			'user':  json2.Any(user)
			'skill': name
		}
	}
}

fn test_role_limits_master_and_delegated_nodes_across_live_mcp_grant_and_revocation() ! {
	root := harness_fixture()!
	defer { os.rmdir_all(root) or {} }
	owner_id := sample_identity()!.principal()!
	user := other_identity()!.principal()!
	third := Identity{'https://third.invalid', 'teammate'}.principal()!
	mut policy := harness_example('dispatch')!
	policy['roles'] = json2.Any({
		'lookup':   json2.Any(strings_any(['read']))
		'planning': json2.Any(strings_any(['brief']))
	})
	policy['owners'] = strings_any([owner_id, user])
	policy['principals'] = json2.Any({
		owner_id: json2.Any({
			'agents': json2.Any(strings_any(['analyst']))
			'audit':  false
			'roles':  strings_any(['lookup'])
		})
		user:     json2.Any({
			'agents': json2.Any(strings_any(['orchestrator']))
			'audit':  false
			'roles':  strings_any(['planning'])
		})
		third:    json2.Any({
			'agents': json2.Any(strings_any(['analyst']))
			'audit':  false
			'roles':  json2.Any([]json2.Any{})
		})
	})
	replace_text(local(root, 'harness.json')!, pretty(policy))!
	owner := workflow_host(root, 'analyst')!
	master := Host{ actor: 'orchestrator', user: user, identify: other_identity, approval: owner.approval }
	mut server := McpSession{ root: root, host: master, protocol: mcp.Session{ initialized: true } }
	list := '{"id":1,"jsonrpc":"2.0","method":"tools/list"}'
	run := '{"id":2,"jsonrpc":"2.0","method":"tools/call","params":{"name":"workflow.inspect","arguments":{"query":"product:dispatch"}}}'
	before := server.protocol.respond(list, server) or { return error('Missing discovery') }
	assert !before.contains('workflow.inspect') && !before.contains('"name":"read"')
	if _ := master.call(root, inspection('product:dispatch')) {
		assert false
	}
	owner.call(root, access_change('grant', user, 'read'))!
	// Receiving an exception cannot turn another owner into a delegator.
	if _ := master.call(root, access_change('grant', third, 'read')) {
		assert false
	}
	after := server.protocol.respond(list, server) or { return error('Missing discovery') }
	assert after.contains('workflow.inspect') && after.contains('"name":"read"')
	assert !after.contains('access.grant')
	answer := server.protocol.respond(run, server) or { return error('Missing reply') }
	assert answer.contains('completed') && answer.contains('product:dispatch')
	pending := master.open(root, false)!
	pending.recheck_roles(master)!
	owner.call(root, access_change('revoke', user, 'read'))!
	if _ := pending.recheck_roles(master) {
		assert false
	}
	assert (server.protocol.respond(list, server) or { return error('Missing discovery') }) == before
	denied := server.protocol.respond(run, server) or { return error('Missing denial') }
	assert !denied.contains('completed') && !denied.contains('product:dispatch')
	if _ := master.call(root, inspection('product:dispatch')) {
		assert false
	}
}
