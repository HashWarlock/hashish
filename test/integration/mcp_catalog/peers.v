module main

import hashish
import json2
import os
import time

// This test program is also the pinned, argument-free stdio extension.
// Verify the host has left out its environment and never expose its stderr.
fn stdio_server() ! {
	if os.getenv('HASHISH_PARENT_TEST') != '' || os.getenv('HASHISH_EXTENSIONS_DIR') != ''
		|| os.getenv('LC_ALL') != 'C' || os.real_path(os.getwd()) != os.real_path(os.dir(os.executable())) {
		return error('Unexpected peer context')
	}
	mut initialized := false
	mut ready := false
	mut fragmented := false
	for {
		line := os.get_raw_line().trim_space()
		if line == '' { return }
		obj := json2.decode[json2.Any](line, strict: true)!.as_map()
		method := obj['method']!.str()
		if method == 'notifications/initialized' {
			check(initialized && !ready && 'id' !in obj)!
			ready = true
			continue
		}
		id := obj['id']!.str()
		mut result := ''
		mut extra := ''
		match method {
			'initialize' {
				check(!initialized)!
				initialized = true
				result = '{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"fixture","version":"1"}}'
			}
			'tools/list' {
				check(ready)!
				result = '{"tools":[{"name":"echo","inputSchema":{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]}},{"name":"hidden","inputSchema":{}}]}'
			}
			'tools/call' {
				params := obj['params']!.as_map()
				check(ready && params['name']!.str() == 'echo')!
				value := params['arguments']!.as_map()['text']!.str()
				match value {
					'stall' { time.sleep(30 * time.second) }
					'exit' { return }
					'overflow' {
						print('x'.repeat(270000))
						flush_stdout()
						return
					}
					'duplicate' { extra = '\n{}' }
					else {}
				}
				eprintln('private diagnostic')
				result = hashish.compact({
					'content': json2.Any([json2.Any({
						'type': json2.Any('text')
						'text': value
					})])
				})
			}
			else { return error('Unexpected peer method') }
		}
		wire := '{"jsonrpc":"2.0","id":"' + id + '","result":' + result + '}' + extra + '\r\n'
		if method == 'tools/list' && !fragmented {
			fragmented = true
			print(wire[..5])
			flush_stdout()
			time.sleep(5 * time.millisecond)
			print(wire[5..])
		} else {
			print(wire)
		}
		flush_stdout()
	}
}

struct PeerGrant {
mut:
	denied bool
}

fn peer_catalog(who string, scope string, peer hashish.VroomMcpPeer, mut grant PeerGrant) !hashish.VroomMcpCatalog {
	expected := hashish.vroom_mcp_binding(who, scope, peer)!
	return hashish.connect_vroom_mcp(who, scope, [peer], fn [who, scope, expected, mut grant] (principal string, product string, server string, binding string, raw string) i64 {
		if principal != who || product != scope || server != 'sample' || binding != expected {
			return 0
		}
		if raw == 'hidden' { return 1 }
		if raw == '' || (raw == 'echo' && !grant.denied) { return time.now().unix() + 60 }
		return 0
	})!
}

fn no_peer(who string, peer hashish.VroomMcpPeer) ! {
	mut denied := &PeerGrant{}
	catalog := peer_catalog(who, 'billing', peer, mut denied)!
	defer { catalog.close() }
	if _ := catalog.refresh() { return error('Unexpected discovery') }
}

// Close from inside the last server grant lookup before HTTP dispatch.
// The loopback server must observe zero traffic, even if the grant is live.
fn close_before_send(who string, peer hashish.VroomMcpPeer) ! {
	mut handles := chan hashish.VroomMcpCatalog{cap: 1}
	mut counter := &GrantCount{}
	catalog := hashish.connect_vroom_mcp(who, 'billing', [peer], fn [handles, mut counter] (_ string, _ string, _ string, _ string, _ string) i64 {
		counter.checks++
		// Selection, catalog admission, managed exchange, pre-send.
		if counter.checks == 4 {
			active := <-handles
			active.close()
		}
		return time.now().unix() + 60
	})!
	defer { catalog.close() }
	handles <- catalog
	if _ := catalog.refresh() { return error('Closed server reached discovery') }
	check(counter.checks == 4)!
}

struct GrantCount {
mut:
	checks int
}

fn managed_probe(who string, peer hashish.VroomMcpPeer, mode string, bearer string) ! {
	if mode == 'close' {
		close_before_send(who, peer)!
		return
	}
	if mode in ['invalid', 'redirect', 'challenge', 'wrong-id', 'wrong-session', 'double-session',
		'media', 'expired', 'oversize', 'malformed-event'] {
		no_peer(who, peer)!
		return
	}
	mut grant := &PeerGrant{}
	catalog := peer_catalog(who, 'billing', peer, mut grant)!
	defer { catalog.close() }
	offer := catalog.refresh()!.as_map()
	rows := offer['tools']!.as_array()
	name := 'mcp__Review__echo'
	check(rows.len == 1 && rows[0].as_map()['name']!.str() == name && !hashish.compact(offer).contains('hidden'))!
	revision := offer['revision']!.str()
	if mode == 'replace' {
		hashish.store_vroom_mcp_bearer(who, 'billing', peer, 'different-sample')!
	}
	if mode == 'restore' { hashish.store_vroom_mcp_bearer(who, 'billing', peer, bearer)! }
	if mode == 'erase' { hashish.forget_vroom_mcp_bearer(who, 'billing', peer)! }
	bad := mode in ['stall', 'exit', 'duplicate', 'overflow', 'replace', 'restore', 'erase', 'uncertain',
		'echo-token', 'echo-session']
	value := if bad && !mode.starts_with('echo-') { mode } else { 'Release ready' }
	args := hashish.compact({
		'text': json2.Any(value)
	})
	if mode == 'benchmark' {
		mut samples := []i64{}
		for i in 0 .. 110 {
			timer := time.new_stopwatch()
			reply := catalog.call(revision, name, args)!
			elapsed := timer.elapsed().nanoseconds()
			check(reply.as_map()['output']!.as_array()[0].as_map()['text']!.str() == 'Release ready')!
			if i >= 10 { samples << elapsed }
		}
		println(hashish.compact(json2.Any(samples.map(json2.Any(it)))))
		return
	}
	answer := catalog.call(revision, name, args) or {
		if !bad { return error('Approved call lost') }
		if _ := catalog.refresh() { return error('Silent reconnect') }
		return
	}
	if bad { return error('Unexpected success') }
	check(answer.as_map()['output']!.as_array()[0].as_map()['text']!.str() == 'Release ready')!
	grant.denied = true
	if _ := catalog.call(revision, name, args) { return error('Revoked tool admitted') }
	fresh := catalog.refresh()!.as_map()
	check(fresh['tools']!.as_array().len == 0 && fresh['revision']!.str() != revision)!
	catalog.close()
	if _ := catalog.refresh() { return error('Closed catalog reopened') }
}

fn transport_probe() ! {
	check(os.args.len == 6)!
	who := 'sha256:' + os.args[3]
	mode := os.args[5]
	if os.args[2] == 'stdio' {
		peer := hashish.VroomMcpPeer{
			id:            'sample'
			name:          'Review'
			worker:        'ext.mcp-review'
			worker_digest: os.args[4]
			timeout_ms:    if mode == 'stall' { 1500 } else { 5000 }
		}
		managed_probe(who, peer, mode, '')!
	} else {
		check(os.args[2] == 'http' && os.args[4].int().str() == os.args[4])!
		peer := hashish.VroomMcpPeer{
			id:             'sample'
			name:           'Review'
			url:            'http://127.0.0.1:' + os.args[4] + '/mcp'
			allow_loopback: true
		}
		token := os.get_raw_line().trim_space()
		hashish.store_vroom_mcp_bearer(who, 'billing', peer, token)!
		defer { hashish.forget_vroom_mcp_bearer(who, 'billing', peer) or {} }
		// The same credential must be inaccessible under a changed origin
		// or a different principal, even when the host grants both scopes.
		no_peer(who, hashish.VroomMcpPeer{ ...peer, url: peer.url + '/other' })!
		no_peer('sha256:' + (if who[7] == `1` { '2' } else { '1' }) + who[8..], peer)!
		mut other := &PeerGrant{}
		foreign := peer_catalog(who, 'gateway', peer, mut other)!
		defer { foreign.close() }
		if _ := foreign.refresh() { return error('Wrong product') }
		managed_probe(who, peer, mode, token)!
		if mode != 'erase' { hashish.forget_vroom_mcp_bearer(who, 'billing', peer)! }
		no_peer(who, peer)!
	}
	println('Checked ' + mode)
}
