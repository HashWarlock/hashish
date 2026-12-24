module engine

import hashish.internal.auth { Identity }
import hashish.internal.catalog { init_catalog, sync }
import hashish.internal.mcp
import hashish.internal.model { encode, field, parse_json, pretty, str_field, strings_any }
import hashish.internal.storage { local, read_object, write_new }
import hashish.internal.telemetry { audit_report }
import json2
import os
import rand

fn mcp_identity() !Identity {
	return Identity{'https://example.invalid', 'mcp-user'}
}

fn mcp_fixture() !McpSession {
	return mcp_fixture_as('analyst')!
}

fn mcp_fixture_as(agent string) !McpSession {
	root := os.join_path(os.temp_dir(), 'hs-mcp-' + rand.uuid_v4())
	init_catalog(root, {
		'seed': os.join_path(@VMODROOT, 'examples', 'dispatch.seed.json')
	})!
	mut policy := read_object(os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json'))!
	user := mcp_identity()!.principal()!
	policy['principals'] = json2.Any({
		user: json2.Any({
			'agents': json2.Any(strings_any([agent]))
			'audit': false
		})
	})
	write_new(local(root, 'harness.json')!, pretty(policy))!
	h := load_harness(root, '')!
	return new_mcp_session(root, Host{ actor: agent, approval: h.broker.pin, identify: mcp_identity })!
}

fn mcp_reply(mut session McpSession, line string) !map[string]json2.Any {
	reply := session.protocol.respond(line, session) or { return error('Expected a reply to ' + line) }
	msg := parse_json(reply)!.as_map()
	assert str_field(msg, 'jsonrpc') == '2.0'
	return msg
}

fn mcp_request(mut session McpSession, method string, params string) !map[string]json2.Any {
	msg := mcp_reply(mut session, '{"jsonrpc":"2.0","id":1,"method":"${method}","params":${params}}')!
	assert field(msg, 'id').int() == 1
	return msg
}

fn mcp_init(mut session McpSession, requested string) !string {
	msg := mcp_request(mut session, 'initialize', '{"protocolVersion":"${requested}"}')!
	result := field(msg, 'result').as_map()
	assert str_field(field(result, 'serverInfo').as_map(), 'name') == 'hashish'
	return str_field(result, 'protocolVersion')
}

fn mcp_code(msg map[string]json2.Any) int {
	return field(field(msg, 'error').as_map(), 'code').int()
}

fn mcp_call(mut session McpSession, tool string, args string) !json2.Any {
	msg := mcp_request(mut session, 'tools/call', '{"name":"${tool}","arguments":${args}}')!
	result := msg['result']!.as_map()
	text := str_field(result['content']!.as_array()[0].as_map(), 'text')
	if field(result, 'isError').bool() {
		return error(text)
	}
	return parse_json(text)!
}

fn test_mcp_protocol_and_tools() ! {
	mut session := mcp_fixture()!
	defer { os.rmdir_all(session.root) or {} }
	pong := mcp_reply(mut session, '{"jsonrpc":"2.0","id":"abc","method":"ping"}\r\n')!
	assert str_field(pong, 'id') == 'abc'
	assert 'result' in pong
	assert mcp_code(mcp_request(mut session, 'tools/list', '{}')!) == -32002
	assert mcp_init(mut session, '2025-06-18')! == '2025-06-18'
	assert session.protocol.respond('{"jsonrpc":"2.0","method":"notifications/initialized"}', session) == none
	assert mcp_init(mut session, 'unknown')! == '2025-11-25'
	refs := mcp_request(mut session, 'tools/list', '{}')!
	tools := refs['result']!.as_map()['tools']!.as_array()
	assert tools.map(str_field(it.as_map(), 'name')) == ['brief', 'compare', 'find', 'outcome', 'read']
	for tool in tools {
		assert tool.as_map()['annotations']!.as_map()['readOnlyHint']!.bool()
		assert !tool.as_map()['inputSchema']!.as_map()['additionalProperties']!.bool()
	}
}

fn test_mcp_bad_requests_do_not_end_session() ! {
	mut session := mcp_fixture()!
	defer { os.rmdir_all(session.root) or {} }
	for invalid in ['{', '\r\n', '{}{}'] {
		msg := mcp_reply(mut session, invalid)!
		assert mcp_code(msg) == -32700
		assert field(msg, 'id') is json2.Null
	}
	for invalid in ['null', '[]', '{"method":"ping"}', '{"jsonrpc":"2.0","id":1.5,"method":"ping"}',
		'{"jsonrpc":"2.0","id":null,"method":"ping"}'] {
		assert mcp_code(mcp_reply(mut session, invalid)!) == -32600
	}
	assert mcp_code(mcp_request(mut session, 'initialize', '{}')!) == -32602
	assert mcp_init(mut session, '2025-11-25')! == '2025-11-25'
	assert mcp_code(mcp_request(mut session, 'write', '{}')!) == -32601
	for params in ['null', '[]'] {
		assert mcp_code(mcp_request(mut session, 'tools/call', params)!) == -32602
	}
	for params in ['{}', '{"name":"read","arguments":{}}',
		'{"name":"find","arguments":{"query":" "}}',
		'{"name":"find","arguments":{"query":"x","kind":true}}',
		'{"name":"read","arguments":{"id":"a","extra":1}}',
		'{"name":"read","arguments":"x"}',
		'{"name":"memory_search","arguments":{"query":"product:dispatch"}}',
		'{"name":"memory_get","arguments":{"id":"product:dispatch"}}',
		'{"name":"memory_neighbors","arguments":{"id":"product:dispatch"}}'] {
		result := mcp_request(mut session, 'tools/call', params)!['result']!.as_map()
		assert field(result, 'isError').bool()
	}
	for limit in ['0', '1.5', '51', '"1"', 'true', 'null'] {
		if _ := mcp_call(mut session, 'find', '{"query":"x","limit":${limit}}') {
			assert false, 'MCP accepted invalid limit ' + limit
		}
	}
	assert 'result' in mcp_request(mut session, 'ping', '{}')!
}

fn test_generation_consent_checks_raw_mcp_and_cli_aliases_before_tool_dispatch() ! {
	original := mcp_fixture_as('orchestrator')!
	root := original.root
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'harness.json')
	mut policy := read_object(path)!
	template := os.read_file(os.join_path(@VMODROOT, 'examples', 'vroom', 'model.json'))!
	worker := parse_json(template.replace('REPLACE_WITH_REVIEWED_BINARY_DIGEST', 'a'.repeat(64)))!.as_map()
	policy['extensions'] = field(worker, 'extensions')
	for key in ['tools', 'toolchains', 'productManagement'] {
		mut items := field(policy, key).as_array().clone()
		items << field(worker, key).as_array()
		policy[key] = items
	}
	mut skills := field(policy, 'skills').as_map().clone()
	skills['ask'] = field(field(worker, 'skills').as_map(), 'vroom_generate')
	skills['local_reply'] = field(field(worker, 'skills').as_map(), 'local_reply')
	policy['skills'] = skills
	os.write_file(path, pretty(policy))!
	h := load_harness(root, '')!
	host := Host{ ...original.host, approval: h.broker.pin }
	mut session := new_mcp_session(root, host)!
	mcp_init(mut session, '2025-11-25')!
	bad := r'{"allowToolCalls":true,"toolCallLimit":2,"tool\u0043allLimit":3}'
	rounded := '{"allowToolCalls":true,"toolCallLimit":2.0000000000000001}'
	for args in [bad, rounded, '{"allowToolCalls":false,"allowToolCalls":true}'] {
		if _ := mcp_call(mut session, 'ask', args) {
			assert false
		} else {
			assert err.msg().starts_with('Ambiguous catalog read consent')
		}
	}
	// The alias is resolved by the authorized host. A different skill
	// sees its ordinary argument validation even with matching field names.
	if _ := mcp_call(mut session, 'find', bad) {
		assert false
	} else {
		assert !err.msg().contains('Ambiguous catalog read consent')
	}
	assert mcp_call(mut session, 'find', '{"query":"product:dispatch","limit":1e0}')!.as_array().len == 1
	args_path := os.join_path(root, 'args.json')
	for action in ['vroom.cli', 'cli.run'] {
		data := if action == 'vroom.cli' { rounded } else { '{"skill":"ask","args":' + bad + '}' }
		os.write_file(args_path, data)!
		if _ := host.call(root, Operation{
			action:  action
			path:    args_path
			request: {'tool': json2.Any('vroom.generate')}
		}) {
			assert false
		} else {
			assert err.msg().starts_with('Ambiguous catalog read consent'), err.msg()
		}
	}
}

fn test_mcp_follows_hash_and_reopens_after_sync() ! {
	mut session := mcp_fixture()!
	root := session.root
	defer { os.rmdir_all(root) or {} }
	mcp_init(mut session, '2025-11-25')!
	query := '{"query":"product:dispatch","kind":"product","limit":1}'
	hits := mcp_call(mut session, 'find', query)!.as_array()
	assert hits.len == 1
	hash := str_field(hits[0].as_map(), 'hash')
	args := '{"id":"${hash}"}'
	node := mcp_call(mut session, 'read', args)!
	assert str_field(node.as_map(), 'id') == 'product:dispatch'
	brief := mcp_call(mut session, 'brief', '{"query":"product:dispatch","depth":1}')!
	assert field(brief.as_map(), 'evidence').as_array().len > 1
	os.write_file(os.join_path(root, 'docs', 'SAD.md'), '# Vermilion')!
	if _ := mcp_call(mut session, 'read', args) {
		assert false, 'MCP returned stale data after a document edit'
	} else {
		assert err.msg().contains('sync')
	}
	sync(root)!
	updated := mcp_call(mut session, 'find', '{"query":"Vermilion"}')!
	assert str_field(updated.as_array()[0].as_map(), 'id') == 'document:docs/SAD.md'
	missing := mcp_request(mut session, 'tools/call', '{"name":"read","arguments":{"id":"missing"}}')!
	assert missing['result']!.as_map()['isError']!.bool()
}

fn test_mcp_requires_sign_in_and_binds_principal() ! {
	original := mcp_fixture()!
	defer { os.rmdir_all(original.root) or {} }
	assert original.host.user == mcp_identity()!.principal()!
	unauthenticated := Host{ ...original.host, user: '', identify: fn () !Identity {
		return error('Sign in required')
	} }
	if _ := new_mcp_session(original.root, unauthenticated) {
		assert false, 'Session started without authentication'
	}
	changed := Host{ ...original.host, identify: fn () !Identity {
		return Identity{'https://example.invalid', 'another-person'}
	} }
	mut session := McpSession{ root: original.root, host: changed, protocol: mcp.Session{ initialized: true } }
	assert mcp_code(mcp_request(mut session, 'tools/list', '{}')!) == -32001
	if _ := mcp_call(mut session, 'read', '{"id":"product:dispatch"}') {
		assert false, 'MCP reused a session after the principal changed'
	} else {
		assert err.msg().contains('Signed-in user changed')
	}
}

fn test_mcp_only_valid_requests_change_state_or_reach_the_host() ! {
	mut session := mcp_fixture()!
	defer { os.rmdir_all(session.root) or {} }
	before := audit_report(session.root, '', '', 10)!
	assert session.protocol.respond('{"jsonrpc":"2.0","method":"initialize","params":{"protocolVersion":"2025-11-25"}}', session) == none
	for invalid in ['{"jsonrpc":"2.0","id":true,"method":"initialize"}',
		'{"jsonrpc":"2.0","id":0,"method":false}',
		'{"jsonrpc":"1.0","id":"x","method":"initialize"}'] {
		msg := mcp_reply(mut session, invalid)!
		assert mcp_code(msg) == -32600
		assert field(msg, 'id') is json2.Null
	}
	assert mcp_code(mcp_request(mut session, 'initialize', '{"protocolVersion":1}')!) == -32602
	assert mcp_code(mcp_request(mut session, 'tools/call', '{}')!) == -32002
	assert !session.protocol.initialized
	assert mcp_init(mut session, '2025-06-18-extra')! == '2025-11-25'
	assert session.protocol.respond('{"jsonrpc":"2.0","method":"tools/call","params":{"name":"read"}}', session) == none
	assert mcp_code(mcp_request(mut session, 'initialize', 'null')!) == -32602
	assert mcp_code(mcp_request(mut session, 'tools/call/extra', '{}')!) == -32601
	assert session.protocol.initialized
	assert encode(audit_report(session.root, '', '', 10)!) == encode(before)
}

fn test_mcp_vroom_skills_cannot_impersonate_another_member() ! {
	mut session := mcp_fixture_as('mapper')!
	defer { os.rmdir_all(session.root) or {} }
	mcp_init(mut session, '2025-11-25')!
	list := mcp_request(mut session, 'tools/list', '{}')!
	tools := field(field(list, 'result').as_map(), 'tools').as_array()
	mut found := []string{}
	for tool in tools {
		name := str_field(tool.as_map(), 'name')
		if !name.starts_with('vroom_') { continue }
		found << name
		assert field(field(tool.as_map(), 'annotations').as_map(), 'readOnlyHint').bool() == (name !in ['vroom_run', 'vroom_write'])
	}
	assert found == ['vroom_context', 'vroom_handoff', 'vroom_read', 'vroom_run', 'vroom_stats', 'vroom_write']
	id := rand.uuid_v4()
	req := rand.uuid_v4()
	args := '{"id":"${id}","requestId":"${req}","revision":0,"action":"create","title":"On call"}'
	ack := mcp_call(mut session, 'vroom_write', args)!
	assert field(ack.as_map(), 'revision').int() == 1
	assert mcp_call(mut session, 'vroom_write', args)! == ack
	if _ := mcp_call(mut session, 'vroom_write',
		'{"id":"${id}","requestId":"${rand.uuid_v4()}","revision":1,"actor":"curator","action":"message","message":"Injected"}') {
		assert false
	}
	room := mcp_call(mut session, 'vroom_read', '{"id":"${id}"}')!.as_map()
	assert field(room, 'entries').as_array().len == 1
	packet := mcp_call(mut session, 'vroom_context', '{"id":"${id}","revision":1,"budgetBytes":2048}')!.as_map()
	assert field(packet, 'bytes').int() <= 2048
	assert field(packet, 'evidence').as_array().len > 0
}
