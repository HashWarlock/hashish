module engine

import hashish.internal.auth { Identity }
import hashish.internal.broker
import hashish.internal.catalog { init_catalog }
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, pretty, sha, str_field, strings_any }
import hashish.internal.storage { local, read_object, set_owner_grant, write_new }
import hashish.internal.telemetry { audit_report }
import hashish.internal.vroom
import json2
import os
import rand

// Exercise a real pinned policy and personal grant store on one long-lived
// MCP connection. None of the test's tools needs an external service.
struct CapabilityClock {
mut:
	now    i64
	issued i64 = 1000
}

fn matrix_identity(person string) Identity {
	return Identity{'https://example.invalid', person}
}

fn matrix_alias(tool string) string {
	return 'check_' + tool.replace('.', '_')
}

fn matrix_session(root string, tools []string, clock &CapabilityClock) !McpSession {
	init_catalog(root, {
		'seed': os.join_path(@VMODROOT, 'examples', 'dispatch.seed.json')
	})!
	mut policy := read_object(os.join_path(@VMODROOT, 'examples', 'harness', 'dispatch.json'))!
	policy.delete('workflows')
	policy.delete('securityPacks')
	policy.delete('securityAgent')
	policy['directives'] = []json2.Any{}
	policy['tools'] = strings_any(tools)
	policy['toolchains'] = strings_any(['v-native', 'node-drivers', 'extension-v1'])
	policy['productManagement'] = strings_any(broker.management_tools)
	fragment := os.read_file(os.join_path(@VMODROOT, 'examples', 'vroom', 'model.json'))!
	manifest := parse_json(fragment.replace('sha256:REPLACE_WITH_REVIEWED_BINARY_DIGEST', sha('no executable')))!.as_map()
	policy['extensions'] = field(manifest, 'extensions')
	mut skills := map[string]json2.Any{}
	for tool in tools {
		steps := if tool == 'catalog.publish' { ['catalog.review', tool] } else { [tool] }
		mut skill := {
			'description': json2.Any('Private description for ' + matrix_alias(tool))
			'steps':       strings_any(steps)
		}
		if steps[0] == 'catalog.review' { skill['backend'] = 'mongodb' }
		skills[matrix_alias(tool)] = skill
	}
	policy['skills'] = skills
	policy['agents'] = json2.Any({
		'orchestrator': json2.Any([]json2.Any{})
	})
	policy['roles'] = json2.Any(map[string]json2.Any{})
	owner := matrix_identity('owner').principal()!
	user := matrix_identity('member').principal()!
	binding := json2.Any({
		'agents': json2.Any(strings_any(['orchestrator']))
		'audit':  false
		'roles':  []json2.Any{}
	})
	policy['principals'] = json2.Any({
		owner: binding
		user:  binding
	})
	policy['owners'] = strings_any([owner])
	write_new(local(root, 'harness.json')!, pretty(policy))!
	h := load_harness(root, '')!
	assert h.broker.denied.len == 0
	return new_mcp_session(root, Host{
		actor:    'orchestrator'
		approval: h.broker.pin
		identify: fn [clock] () !Identity {
			if clock.now >= contracts.oauth_expiry(clock.issued, 60) {
				return error('Session expired')
			}
			return matrix_identity('member')
		}
	})!
}

fn matrix_change(s McpSession, tools []string, granted bool) ! {
	owner := matrix_identity('owner').principal()!
	for tool in tools {
		assert set_owner_grant(s.root, 'dispatch', s.host.approval, s.host.user, matrix_alias(tool), owner, granted)!
	}
}

// Invalid input is intentional. The approved request must reach the schema
// boundary. Any other request must stop before that boundary. This exercises
// catalog publication and the model worker without performing either action.
fn matrix_call(s McpSession, tool string, state string) ! {
	if _ := s.invoke_tool({
		'skill': json2.Any(matrix_alias(tool))
		'args':  json2.Any({
			'unexpected': json2.Any('private argument marker')
		})
	}, false) {
		assert false, tool
	} else {
		expected := match state {
			'permitted' { 'args' }
			'expired' { 'Session expired' }
			else { 'Skill not granted' }
		}
		assert err.msg().contains(expected), '${tool} ${state} ${err.msg()}'
		assert !err.msg().contains('private argument marker')
	}
}

fn matrix_references(s McpSession, room string, allowed bool) ! {
	target := 'vroom://dispatch/' + room
	resolved := s.host.call(s.root, Operation{
		action:  'vroom.resolve'
		request: {
			'to':         json2.Any(target)
			'references': strings_any([target + '/entry/2'])
		}
	}) or {
		assert !allowed, err.msg()
		assert !err.msg().contains('reference marker')
		return
	}
	assert allowed
	assert encode(resolved).contains('permitted reference marker')
	assert !encode(resolved).contains('other reference marker')
}

fn matrix_scope(s McpSession, tools []string, state string) ! {
	permitted := state == 'permitted'
	for tool in tools { matrix_call(s, tool, state)! }
	available := s.list_tools() or {
		assert state == 'expired' && err.msg() == 'Session expired'
		return
	}
	assert state != 'expired'
	declarations := field(available.as_map(), 'tools').as_array()
	assert declarations.len == if permitted { tools.len } else { 0 }, encode(declarations.map(str_field(it.as_map(), 'name')))
	h := s.host.open(s.root, true)!
	available_reads := h.discovery_catalog(s.host.actor)
	offers := available_reads.tools.map(declaration(it))
	for tool in tools {
		alias := matrix_alias(tool)
		assert declarations.any(str_field(it.as_map(), 'name') == alias) == permitted
		assert h.broker.permits(s.host.actor, tool) == permitted
		assert h.can_offer_read(s.host.actor, alias) == (permitted && tool in [
			'context.query',
			'context.get',
			'context.build',
		])
	}
	if !permitted {
		assert offers.len == 0 && available_reads.hash == ''
		assert h.model_providers(s.host.actor).len == 0
		assert h.map_skills(s.host.actor, false).len == 0
		assert !encode(h.map_capabilities(s.host.actor)).contains('check_')
		return
	}
	assert offers.len == 3
	assert h.model_providers(s.host.actor).len == 1
	packet := vroom.read_packet(h.graph, {
		'product':  json2.Any('dispatch')
		'revision': 1
		'pins':     json2.Any([]json2.Any{})
		'entries':  json2.Any([]json2.Any{})
	}, 32768, [], offers, h.graph.digest)!
	payload := encode(packet)
	for tool in tools {
		assert payload.contains('Private description for ' + matrix_alias(tool)) == tool.starts_with('context.')
	}
	assert !payload.contains('reference marker') && !payload.contains('private argument marker')
}

// A previously valid provider packet must not keep the removed skill
// callable. The other two catalog reads and room reference remain usable.
fn matrix_selective_withdrawal(s McpSession, room string) ! {
	actor := s.host.actor
	before := s.host.open(s.root, true)!
	original := before.discovery_catalog(actor)
	offers := original.tools.map(declaration(it))
	packet := vroom.read_packet(before.graph, {
		'product':  json2.Any('dispatch')
		'revision': 1
		'pins':     json2.Any([]json2.Any{})
		'entries':  json2.Any([]json2.Any{})
	}, 32768, [], offers, before.graph.digest)!.as_map()
	tool := 'context.query'
	alias := matrix_alias(tool)
	call := {
		'name':      json2.Any(alias)
		'id':        'provider_1'
		'arguments': '{"query":"dispatch"}'
		'replay':    'safe'
		'requestId': 'second'
	}
	assert before.catalog_call(actor, packet, call)!.step == tool
	matrix_change(s, [tool], false)!
	current := s.host.open(s.root, true)!
	if _ := current.catalog_call(actor, packet, call) {
		assert false
	} else {
		assert err.msg() == 'Model tool unavailable'
	}
	remaining := current.discovery_catalog(actor)
	assert original.hash != remaining.hash
	assert remaining.tools.map(it.name) == [matrix_alias('context.build'), matrix_alias('context.get')]
	assert !encode(s.list_tools()!).contains(alias)
	matrix_call(s, tool, 'revoked')!
	matrix_references(s, room, true)!
	matrix_change(s, [tool], true)!
	fresh := s.host.open(s.root, true)!
	assert fresh.discovery_catalog(actor).tools.len == 3
}

fn test_all_broker_capabilities_observe_a_live_principal_and_constrain_model_inputs() ! {
	root := os.join_path(os.temp_dir(), 'hs-capability-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	mut tools := broker.harness_tools.clone()
	tools << 'ext.model-local'
	mut clock := &CapabilityClock{ now: 1000 }
	s := matrix_session(root, tools, clock)!
	matrix_scope(s, tools, 'denied')!
	matrix_change(s, tools, true)!
	room := rand.uuid_v4()
	for revision, text in ['Check release', 'permitted reference marker', 'other reference marker'] {
		mut args := {
			'id':        json2.Any(room)
			'revision':  json2.Any(revision)
			'requestId': json2.Any(rand.uuid_v4())
		}
		args['action'] = if revision == 0 { 'create' } else { 'message' }
		args[if revision == 0 { 'title' } else { 'message' }] = text
		s.invoke_tool({
			'skill': json2.Any(matrix_alias('vroom.write'))
			'args':  json2.Any(args)
		}, false)!
	}
	matrix_scope(s, tools, 'permitted')!
	matrix_references(s, room, true)!
	clock.now = 1060
	matrix_scope(s, tools, 'expired')!
	matrix_references(s, room, false)!
	// The test identity source now issues a fresh session to the same person.
	clock.issued = clock.now
	matrix_selective_withdrawal(s, room)!
	matrix_change(s, tools, false)!
	matrix_scope(s, tools, 'revoked')!
	matrix_references(s, room, false)!
	report := audit_report(root, '', '', 500)!.as_map()
	events := field(report, 'events').as_array()
	assert events.len > 0 && !field(report, 'truncated').bool()
	for tool in tools {
		skill := 'skill.' + matrix_alias(tool)
		rows := events.filter(str_field(it.as_map(), 'action') == skill)
		assert rows.filter(str_field(it.as_map(), 'outcome') == 'denied').len >= 2
		assert rows.any(str_field(it.as_map(), 'outcome') == 'started')
	}
	for marker in ['private argument marker', 'reference marker', 'Private description for'] {
		assert !encode(report).contains(marker)
	}
	println('${tools.len} capabilities, 4 states, ${events.len} audit events')
}
