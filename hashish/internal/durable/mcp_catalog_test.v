module durable

import hashish.internal.model { encode, field, parse_json, render, sha, str_field }
import json2
import os
import time

const mcp_ready = '{"protocolVersion":"2025-11-25","capabilities":{"tools":{"listChanged":true}},"serverInfo":{"name":"fixture","version":"1"}}'
const mcp_simple = '{"tools":[{"name":"lookup","inputSchema":{}}]}'
const mcp_answer = '{"content":[{"type":"text","text":"Ready","_meta":{"private":"drop"}}],"_meta":{"private":"drop"}}'
const mcp_changed = '{"jsonrpc":"2.0","method":"notifications/tools/list_changed"}'

struct McpProbe {
mut:
	init     string = mcp_ready
	listing  string = mcp_simple
	result   string = mcp_answer
	seen     []string
	calls    []string
	bad      string
	server   bool = true
	deny     string
	observer fn (string) ! = fn (_ string) ! {}
}

fn (mut probe McpProbe) binding(id string, name string, alias string) McpServer {
	return McpServer{
		id:       id
		name:     name
		alias:    alias
		exchange: fn [mut probe] (wire string) !string {
			request := parse_json(wire)!.as_map()
			method := str_field(request, 'method')
			probe.seen << method
			probe.observer(method)!
			assert str_field(request, 'jsonrpc') == '2.0'
			if method == 'notifications/initialized' {
				assert 'id' !in request
				return if probe.bad == 'notification' { '{}' } else { '' }
			}
			id := str_field(request, 'id')
			assert id != ''
			params := query_object(request, 'params')!
			value := match method {
				'initialize' {
					assert str_field(params, 'protocolVersion') == '2025-11-25'
					probe.init
				}
				'tools/list' { probe.listing }
				'tools/call' {
					probe.calls << encode(params)
					probe.result
				}
				else { return error('Unexpected MCP method') }
			}
			if probe.bad == 'transport' { return error('sensitive host diagnostics') }
			if probe.bad == 'unmatched' {
				return '{"jsonrpc":"2.0","id":"other","result":' + value + '}'
			}
			if probe.bad == 'duplicate' {
				return '{"jsonrpc":"2.0","id":"other","\\u0069d":"' + id + '","result":' + value + '}'
			}
			if probe.bad == 'error' {
				return '{"jsonrpc":"2.0","id":"' + id + '","error":{},"result":' + value + '}'
			}
			return '{"jsonrpc":"2.0","id":"' + id + '","result":' + value + '}'
		}
	}
}

fn (mut p McpProbe) open() !McpCatalog {
	return open_mcp_catalog(sha('owner'), [p.binding('one', 'Billing', '')], fn [mut p] (principal string, id string, raw string) bool {
		return principal == sha('owner') && id == 'one' && p.server && (raw == '' || raw != p.deny)
	})!
}

fn mcp_ticket(catalog McpCatalog) !string {
	snapshot := catalog.refresh()!.as_map()
	revision := str_field(snapshot, 'revision')
	assert revision != ''
	return revision
}

fn mcp_rejected(catalog McpCatalog, revision string, name string, args string) {
	catalog.call(revision, name, args) or {
		assert err.msg() == mcp_unavailable
		return
	}
	assert false
}

fn test_mcp_pinned_server_order_aliases_tool_collisions_and_schemas() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-mcp-catalog.json').to_string()
	fixture := parse_json(raw)!.as_map()
	assert str_field(fixture, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	for scenario in field(fixture, 'cases').as_array() {
		data := scenario.as_map()
		mut probes := []&McpProbe{}
		mut servers := []McpServer{}
		for server in field(data, 'servers').as_array() {
			row := server.as_map()
			mut init := parse_json(mcp_ready)!.as_map().clone()
			init['instructions'] = field(row, 'instructions')
			mut p := &McpProbe{
				init:    encode(init)
				listing: encode({
					'tools': field(row, 'tools')
				})
				server:  field(row, 'granted').bool()
			}
			probes << p
			servers << p.binding(str_field(row, 'id'), str_field(row, 'name'), str_field(row, 'alias'))
		}
		catalog := open_mcp_catalog(sha('owner'), servers, fn (_ string, id string, _ string) bool {
			return id != 'private'
		})!
		first := catalog.refresh()!.as_map()
		assert render(field(first, 'tools'), .canonical) == render(field(data, 'expected'), .canonical)
		for mut p in probes {
			if !p.server {
				assert p.seen.len == 0
				continue
			}
			assert p.seen == ['initialize', 'notifications/initialized', 'tools/list']
			items := field(parse_json(p.listing)!.as_map(), 'tools').as_array()
			p.listing = encode({
				'tools': json2.Any(items.reverse())
			})
		}
		again := catalog.refresh()!
		assert render(again, .canonical) == render(first, .canonical)
		for p in probes {
			if p.server {
				assert p.seen.len == 4
			} else {
				assert p.seen.len == 0
			}
		}
		catalog.close()
	}
}

fn test_mcp_refresh_uses_authorized_bindings_even_when_declarations_match() ! {
	mut p := &McpProbe{ listing: '{"tools":[{"name":"a-b","description":"Review","inputSchema":{}},{"name":"hidden","inputSchema":{}}]}', deny: 'hidden' }
	catalog := p.open()!
	first := catalog.refresh()!.as_map()
	assert field(first, 'tools').as_array().len == 1
	assert !encode(first).contains('hidden')
	revision := str_field(first, 'revision')
	name := 'mcp__Billing__a_b'
	matches := catalog.search(revision, 'review', 8)!
	assert encode(matches).contains(name)
	before := p.seen.len
	mcp_rejected(catalog, 'unknown', name, '{}')
	assert before == p.seen.len
	p.listing = p.listing.replace('a-b', 'a_b')
	mcp_rejected(catalog, revision, name, '{}')
	assert p.calls.len == 0
	next := mcp_ticket(catalog)!
	assert next != revision
	reply := catalog.call(next, name, '{}')!
	assert !encode(reply).contains('private')
	assert p.calls == ['{"name":"a_b","arguments":{}}']
	p.deny = ''
	if _ := catalog.search(next, 'review', 8) {
		assert false
	}
	updated := catalog.refresh()!.as_map()
	assert field(updated, 'tools').as_array().len == 2
	p.server = false
	mcp_rejected(catalog, str_field(updated, 'revision'), name, '{}')
	assert field(catalog.refresh()!.as_map(), 'tools').as_array().len == 0
	assert p.calls.len == 1
	catalog.close()
	if _ := catalog.refresh() {
		assert false
	}
}

fn test_mcp_transport_rejects_untrusted_envelopes_and_partial_results() ! {
	for fault in ['transport', 'unmatched', 'duplicate', 'error', 'notification', 'version', 'caps',
		'malformed', 'oversize', 'tool-count', 'duplicate-name', 'empty', 'loop', 'cursor', 'credential'] {
		mut p := &McpProbe{ bad: fault }
		match fault {
			'version' { p.init = mcp_ready.replace('2025-11-25', 'other') }
			'caps' { p.init = mcp_ready.replace('{"listChanged":true}', 'null') }
			'malformed' { p.listing = '{"tools":[{"name":"x","inputSchema":1}]}' }
			'oversize' { p.listing = ' '.repeat(262145) }
			'tool-count' {
				p.listing = '{"tools":[' + '{"name":"x","inputSchema":{}},'.repeat(256) + '{}]}'
			}
			'duplicate-name' {
				p.listing = '{"tools":[{"name":"x","inputSchema":{}},{"name":"x","inputSchema":{}}]}'
			}
			'empty' { p.listing = '{"tools":[{"name":"  ","inputSchema":{}}]}' }
			'loop' { p.listing = '{"tools":[],"nextCursor":"same"}' }
			'cursor' { p.listing = '{"tools":[],"nextCursor":2}' }
			'credential' {
				p.listing = '{"tools":[{"name":"x","inputSchema":{"properties":{"password":{"type":"string"}}}}]}'
			}
			else {}
		}
		catalog := p.open()!
		if _ := catalog.refresh() {
			assert false, fault
		} else {
			assert err.msg() == mcp_unavailable
		}
		assert p.calls.len == 0
		if fault == 'loop' {
			assert p.seen.len == 4
		}
		catalog.close()
	}
}

fn test_mcp_schemas_validate_before_effects_and_before_publishing_replies() ! {
	mut p := &McpProbe{ listing: '{"tools":[{"name":"lookup","inputSchema":{"properties":{"id":{"type":"integer","minimum":1}},"required":["id"],"additionalProperties":false},"outputSchema":{"type":"object","required":["open"],"properties":{"open":{"type":"boolean"}}}}]}' }
	catalog := p.open()!
	name := 'mcp__Billing__lookup'
	for args in ['[]', '{}', '{"id":0}', '{"id":1,"other":2}', '{"id":1,"id":1}', r'{"id":1,"\u0069d":1}',
		'{"id":"2"}'] {
		mcp_rejected(catalog, mcp_ticket(catalog)!, name, args)
	}
	valid := p.listing
	p.listing = valid.replace('"minimum":1', '"multipleOf":2')
	mcp_rejected(catalog, mcp_ticket(catalog)!, name, '{"id":2}')
	p.listing = valid.replace('"open":{"type":"boolean"}', '"open":{"type":"boolean","const":true}')
	mcp_rejected(catalog, mcp_ticket(catalog)!, name, '{"id":2}')
	assert p.calls.len == 0
	p.listing = valid
	for invalid in [mcp_answer, '{"content":[],"structuredContent":{"open":1}}',
		'{"content":[{"type":"image"}]}', '{"isError":"false","content":[]}',
		'{"content":[],"structuredContent":{"open":true,"password":"private"}}'] {
		p.result = invalid
		mcp_rejected(catalog, mcp_ticket(catalog)!, name, '{"id":2}')
	}
	assert p.calls.len == 5
	p.result = '{"content":[],"structuredContent":{"open":true}}'
	reply := catalog.call(mcp_ticket(catalog)!, name, '{"id":2}')!.as_map()
	assert str_field(field(reply, 'output').as_array()[0].as_map(), 'text') == '{\n  "open": true\n}'
	p.result = '{"isError":true,"content":[]}'
	failure := catalog.call(mcp_ticket(catalog)!, name, '{"id":2}')!
	assert encode(failure).contains('The MCP tool Billing/lookup failed.')
	assert p.calls.len == 7
	catalog.close()
}

fn test_mcp_reentrant_close_revoke_notify_and_busy_never_retry() ! {
	for action in ['close', 'notify', 'revoke', 'busy'] {
		mut p := &McpProbe{}
		catalog := p.open()!
		ticket := mcp_ticket(catalog)!
		name := 'mcp__Billing__lookup'
		p.observer = fn [catalog, ticket, name, mut p, action] (method string) ! {
			if method != 'tools/call' { return }
			match action {
				'close' { catalog.close() }
				'notify' { catalog.notify('one', mcp_changed)! }
				'revoke' { p.deny = 'lookup' }
				else {
					if _ := catalog.refresh() { return error('Reentrant list') }
					mcp_rejected(catalog, ticket, name, '{}')
				}
			}
		}
		if action == 'busy' {
			response := catalog.call(ticket, name, '{}')!
			assert encode(response).contains('Ready')
		} else {
			mcp_rejected(catalog, ticket, name, '{}')
			mcp_rejected(catalog, ticket, name, '{}')
		}
		assert p.calls.len == 1, action + p.seen.str()
		catalog.close()
	}
}

fn test_mcp_withdrawn_notification_and_failed_refresh_retire_old_ticket() ! {
	mut p := &McpProbe{}
	catalog := p.open()!
	if _ := open_mcp_catalog('private', [p.binding('one', 'Billing', '')], fn (_ string, _ string, _ string) bool {
		return true
	}) {
		assert false
	}
	if _ := open_mcp_catalog(sha('owner'), [p.binding('one', 'A', ''), p.binding('one', 'B', '')], fn (_ string, _ string, _ string) bool {
		return true
	}) {
		assert false
	}
	first := mcp_ticket(catalog)!
	if _ := catalog.notify('unknown', mcp_changed) {
		assert false
	}
	if _ := catalog.notify('one', mcp_changed.replace('"method"', '"id":0,"method"')) {
		assert false
	}
	assert mcp_ticket(catalog)! == first
	catalog.notify('one', mcp_changed)!
	mcp_rejected(catalog, first, 'mcp__Billing__lookup', '{}')
	second := mcp_ticket(catalog)!
	assert second != first
	p.listing = '{"tools":null}'
	if _ := catalog.refresh() {
		assert false
	}
	p.listing = mcp_simple
	mcp_rejected(catalog, second, 'mcp__Billing__lookup', '{}')
	assert p.calls.len == 0
	assert mcp_ticket(catalog)! != second
	catalog.close()
}

fn test_mcp_refresh_and_verified_call_timing() ! {
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{}
	for i in 0 .. (if measuring { 110 } else { 1 }) {
		mut p := &McpProbe{}
		timer := time.new_stopwatch()
		catalog := p.open()!
		ticket := mcp_ticket(catalog)!
		reply := catalog.call(ticket, 'mcp__Billing__lookup', '{}')!
		catalog.close()
		elapsed := timer.elapsed().nanoseconds()
		assert p.seen == ['initialize', 'notifications/initialized', 'tools/list', 'tools/list',
			'tools/call']
		assert p.calls.len == 1
		assert encode(reply).contains('Ready')
		if i >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(encode({
		'servers':  json2.Any(1)
		'listings': 2
		'calls':    1
		'warmup':   10
		'samples':  samples.len
		'p50Ns':    sorted[49]
		'p95Ns':    sorted[94]
		'p99Ns':    sorted[98]
		'ns':       json2.Any(samples.map(json2.Any(it)))
	}))
}

fn test_mcp_revision_binds_peer_and_schema_presence_with_identical_public_tools() ! {
	mut first := &McpProbe{}
	mut second := &McpProbe{}
	catalog := open_mcp_catalog(sha('owner'), [first.binding('one', 'Billing', ''),
		second.binding('two', 'Billing', '')],
		fn [mut first] (_ string, id string, _ string) bool {
			return (id == 'one') == first.server
		})!
	defer { catalog.close() }
	name := 'mcp__Billing__lookup'
	ticket := mcp_ticket(catalog)!
	first.server = false
	mcp_rejected(catalog, ticket, name, '{}')
	second_ticket := mcp_ticket(catalog)!
	second.listing = mcp_simple.replace('"inputSchema":{}', '"inputSchema":{},"outputSchema":{}')
	mcp_rejected(catalog, second_ticket, name, '{}')
	assert first.calls.len == 0 && second.calls.len == 0
}

fn mcp_background(catalog McpCatalog, ticket string, done chan bool) {
	catalog.call(ticket, 'mcp__Billing__lookup', '{}') or {
		done <- err.msg() == mcp_unavailable
		return
	}
	done <- false
}

fn test_mcp_concurrent_change_invalidates_inflight_call() ! {
	mut p := &McpProbe{}
	catalog := p.open()!
	defer { catalog.close() }
	ticket := mcp_ticket(catalog)!
	started := chan bool{cap: 1}
	release := chan bool{cap: 1}
	done := chan bool{cap: 1}
	p.observer = fn [started, release] (method string) ! {
		if method == 'tools/call' {
			started <- true
			select {
				_ := <-release {
				}
				10 * time.second {
					return error('Missing notification')
				}
			}
		}
	}
	spawn mcp_background(catalog, ticket, done)
	select {
		_ := <-started {
		}
		10 * time.second {
			return error('Missing request')
		}
	}
	if _ := catalog.refresh() {
		assert false
	}
	catalog.notify('one', mcp_changed)!
	release <- true
	select {
		refused := <-done {
			assert refused
		}
		10 * time.second {
			return error('Failed to settle')
		}
	}
	assert p.calls.len == 1
	assert mcp_ticket(catalog)! != ticket
}

fn test_pinned_mcp_follow_tools_omits_unadvertised_calls() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-mcp-capabilities.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	cases := field(data, 'cases').as_array()
	assert cases.len == 6
	for item in cases {
		row := item.as_map()
		mut probe := &McpProbe{
			init:    encode(field(row, 'init'))
			listing: encode(field(row, 'listing'))
		}
		catalog := probe.open()!
		defer { catalog.close() }
		names := field(row, 'names').as_array().map('mcp__Billing__' + it.str())
		mut ticket := ''
		for pass in 0 .. 2 {
			if pass == 1 { catalog.notify('one', mcp_changed)! }
			result := catalog.refresh()!.as_map()
			ticket = str_field(result, 'revision')
			assert ticket != ''
			tools := field(result, 'tools').as_array()
			assert tools.map(str_field(it.as_map(), 'name')) == names
		}
		assert probe.seen == field(row, 'seen').as_array().map(it.str())
		if names.len == 0 {
			mcp_rejected(catalog, ticket, 'mcp__Billing__echo', '{"text":"unlisted"}')
			assert probe.seen == ['initialize', 'notifications/initialized']
			assert probe.calls.len == 0
		}
	}
	println('PASS six pinned capability profiles, change notification and unlisted calls')
}

fn test_mcp_no_tools_peer_cannot_block_or_impersonate_another_server() ! {
	mut prompts := &McpProbe{ init: mcp_ready.replace('"tools"', '"prompts"') }
	mut tools := &McpProbe{}
	catalog := open_mcp_catalog(sha('owner'), [prompts.binding('one', 'Docs', ''),
		tools.binding('two', 'Billing', '')], fn (_ string, _ string, _ string) bool {
		return true
	})!
	defer { catalog.close() }
	ticket := mcp_ticket(catalog)!
	catalog.call(ticket, 'mcp__Billing__lookup', '{}')!
	assert tools.calls.len == 1 && prompts.calls.len == 0
	mcp_rejected(catalog, ticket, 'mcp__Docs__lookup', '{}')
	assert prompts.seen == ['initialize', 'notifications/initialized']
	assert tools.calls.len == 1
	println('PASS mixed catalog and isolated routing')
}

fn test_mcp_malformed_tool_capability_is_not_an_empty_catalog() ! {
	for value in ['null', '[]', '"yes"', '1', 'false', '{"listChanged":null}',
		'{"listChanged":"true"}', '{"listChanged":0}'] {
		mut probe := &McpProbe{ init: mcp_ready.replace('{"listChanged":true}', value) }
		catalog := probe.open()!
		defer { catalog.close() }
		if _ := catalog.refresh() { assert false, value }
		assert probe.seen == ['initialize']
	}
	println('PASS eight malformed declarations rejected before acknowledgement')
}

fn test_mcp_pinned_worker_calls_updates_and_namespace_changes() ! {
	raw := $embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-mcp-worker.json').to_string()
	data := parse_json(raw)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	listings := field(data, 'listings').as_array()
	runs := field(data, 'runs').as_array()
	assert runs.len == 7
	mut cases := []int{}
	mut dispatched := 0
	mut updates := 0
	for run in runs {
		mut probes := []&McpProbe{}
		mut servers := []McpServer{}
		for server in field(run.as_map(), 'servers').as_array() {
			row := server.as_map()
			mut probe := &McpProbe{}
			probes << probe
			servers << probe.binding(str_field(row, 'id'), str_field(row, 'name'), str_field(row, 'alias'))
		}
		catalog := open_mcp_catalog(sha('owner'), servers, fn (_ string, _ string, _ string) bool {
			return true
		})!
		defer { catalog.close() }
		mut previous := ''
		for item in field(run.as_map(), 'steps').as_array() {
			step := item.as_map()
			cases << field(step, 'test').int()
			ids := field(step, 'listings').as_array()
			assert ids.len == probes.len
			for i, mut probe in probes {
				probe.listing = encode(listings[ids[i].int()])
			}
			changed := str_field(step, 'changed')
			if changed != '' {
				assert previous != ''
				catalog.notify(changed, mcp_changed)!
				mcp_rejected(catalog, previous, 'mcp__Local__grown', '{}')
				updates++
			}
			listing := catalog.refresh()!.as_map()
			revision := str_field(listing, 'revision')
			assert revision != ''
			if previous != '' {
				assert (revision != previous) == (changed != '')
			}
			previous = revision
			rows := field(listing, 'tools').as_array()
			names := rows.map(str_field(it.as_map(), 'name'))
			namespaces := rows.map(str_field(field(it.as_map(), 'namespace').as_map(), 'name'))
			assert names == field(step, 'names').as_array().map(it.str())
			assert namespaces == field(step, 'namespaces').as_array().map(it.str())
			if 'call' !in step { continue }
			call := field(step, 'call').as_map()
			target := servers.map(it.id).index(str_field(call, 'server'))
			assert target >= 0
			before := probes.map(it.calls.len)
			mut receiver := probes[target]
			expected := field(call, 'result')
			receiver.result = encode(expected)
			args := field(call, 'args')
			result := catalog.call(revision, str_field(call, 'name'), encode(args))!.as_map()
			assert render(field(result, 'structuredOutput'), .canonical) == render(expected, .canonical)
			assert field(result, 'isError').bool() == field(expected.as_map(), 'isError').bool()
			for i, probe in probes {
				assert probe.calls.len == before[i] + int(i == target)
			}
			wire := parse_json(receiver.calls.last())!.as_map()
			assert str_field(wire, 'name') == str_field(call, 'raw')
			assert render(field(wire, 'arguments'), .canonical) == render(args, .canonical)
			dispatched++
		}
	}
	assert cases == [1, 2, 2, 3, 3, 4, 4, 4, 7]
	assert dispatched == 3 && updates == 1
	println('PASS five worker cases, nine snapshots, three routed calls and one live update')
}
