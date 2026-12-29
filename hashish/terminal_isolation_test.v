module hashish

import crypto.sha256
import json2
import os
import time

fn terminal_test_scope(source string) VroomPluginScope {
	return VroomPluginScope{
		principal:     'sha256:' + 'a'.repeat(64)
		product:       'billing'
		room:          '00000000-0000-0000-0000-000000000001'
		bundle_digest: 'sha256:' + sha256.hexhash(source)
	}
}

fn terminal_test_grant(q VroomPluginScope) VroomPluginGrant {
	assert q.product == 'billing'
	return VroomPluginGrant{true, true, true, 1, max_i64}
}

struct TerminalTestLease {
mut:
	calls int
}

fn test_terminal_plugin_on_restricted_runtime() ! {
	node := os.getenv('HASHISH_SANDBOX_NODE')
	if node == '' { return }
	before := os.ls(os.temp_dir())!.filter(it.starts_with('vroom-terminal-'))
	source := "globalThis.chordBridge.send({kind:'write',data:'Billing ready'}); globalThis.chordBridge.send({kind:'exit',code:0});"
	mut times := []i64{}
	for size in [0, 385, 4096, 65536, 262144] {
		program := ' '.repeat(size) + source
		clock := time.new_stopwatch()
		reply := render_vroom_terminal_plugin(terminal_test_scope(program), node, program, terminal_test_grant)!
		times << clock.elapsed().microseconds()
		assert reply.code == 0 && reply.writes == ['Billing ready']
	}
	// Denied modules must never become readable from the renderer.
	restricted := "
		const names = ['fs','node:fs','net','node:tls','node:http','child_process','worker_threads','node:sqlite','inspector','module'];
		for (const name of names) {
			let denied = false;
			try { require(name); } catch { denied = true; }
			if (!denied) throw Error('unexpected builtin');
		}
		if (process.stdout.isTTY || Object.keys(process.env ?? {}).length) throw Error('host exposure');
		globalThis.chordBridge.send({kind:'write',data:'isolated'});
		globalThis.chordBridge.send({kind:'exit',code:0});
	"
	safe := render_vroom_terminal_plugin(terminal_test_scope(restricted), node, restricted, terminal_test_grant)!
	assert safe.writes == ['isolated'] && safe.code == 0
	for bad in ["throw Error('sensitive details');",
		"globalThis.chordBridge.send({kind:'socket_open',socket:1});",
		"globalThis.chordBridge.send({kind:'request',id:1,request:{kind:'clipboard',text:'private'}});",
		"globalThis.chordBridge.send({kind:'write',data:'x'.repeat(65537)});" + source,
		"globalThis.chordBridge.send({kind:'exit',code:256});"] {
		mut denied := false
		render_vroom_terminal_plugin(terminal_test_scope(bad), node, bad, terminal_test_grant) or {
			assert err.msg() == 'Terminal plugin unavailable'
			denied = true
		}
		assert denied
	}
	mut lease := &TerminalTestLease{}
	if _ := render_vroom_terminal_plugin(terminal_test_scope(source), node, source,
		fn [mut lease] (q VroomPluginScope) VroomPluginGrant {
			lease.calls++
			if lease.calls >= 4 { return VroomPluginGrant{true, true, true, 2, max_i64} }
			return terminal_test_grant(q)
		}) {
		assert false
	}
	assert lease.calls >= 4
	after := os.ls(os.temp_dir())!.filter(it.starts_with('vroom-terminal-'))
	assert after.all(it in before)
	println(json2.encode(times))
}
