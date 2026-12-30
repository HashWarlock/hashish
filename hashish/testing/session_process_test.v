module testing

import hashish.internal.model { str_field }
import json2
import os
import time

fn test_private_session_worker_receives_only_delegated_identity() ! {
	tree := make_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	put_source(os.join_path(root, 'plugins', 'billing', 'plugin.json'),
		$embed_file('@VMODROOT/examples/vroom/compiled-facets/plugins/billing/plugin.json').to_string())!
	put_source(os.join_path(root, 'plugins', 'billing', 'worker.v'),
		$embed_file('@VMODROOT/test/integration/session_fixture/worker.v').to_string())!
	opts := FacetOptions{}
	sources := facet_inputs(root, 'plugins', .plugins, opts)!
	assert sources.len == 1 && sources[0].kind == 'worker'
	input := sources[0]
	starts := chan bool{cap: 16}
	denied := chan bool{cap: 1}
	withdraw := chan bool{cap: 1}
	approvals := chan bool{cap: 16}
	permit := fn [input, starts, denied, withdraw, approvals] (a FacetAccess) i64 {
		if a.input != input { return 0 }
		match a.operation {
			'compile', 'publish' {}
			'start', 'member' {
				if a.session != 'planning' { return 0 }
				if a.operation == 'start' { starts <- true }
			}
			'session', 'session_method' {
				if a.actor != Actor{'person', 'ann', ''} || a.session != 'planning' || denied.len > 0 {
					return 0
				}
				if a.operation == 'session_method' {
					if a.member != 'inspect' { return 0 }
					approvals <- true
					if withdraw.len > 0 && approvals.len % 2 == 0 { return 0 }
				}
			}
			else { return 0 }
		}
		return time.now().unix() + 180
	}
	tool := FacetTool{
		name:        'inspect'
		replay_safe: true
		accept:      fn (value json2.Any) bool {
			return value is map[string]json2.Any && str_field(value, 'product') == 'billing'
		}
	}
	loader := compiled_facets(root, 'plugins', .plugins, [FacetBuild{ input: input, tools: [tool] }], permit, opts)!
	defer { loader.close() }
	plugin := loader.plugin_facet('billing', 'worker')!
	h := test_server(Options{})!
	defer { h.close() or {} }
	method := SessionMethod{'inspect', 'send'}
	hash := '1234567890abcdef'
	for bad in [[SessionMethod{'sections', 'read'}], [SessionMethod{'inspect', 'undeclared'}],
		[method, method]] {
		if _ := h.compiled_session_object(plugin, 1, hash, ['read', 'send'], bad) {
			assert false
		}
	}
	if _ := h.compiled_session_object(Plugin{ name: 'ext.billing' }, 1, hash, ['send'], [method]) {
		assert false
	}
	object := h.compiled_session_object(plugin, 1, hash, ['read', 'send'], [method])!
	route := SessionRoute{
		session: 'planning'
		objects: [object]
		access:  fn (actor Actor) SessionAccess {
			if actor.id == 'guest' { return SessionAccess{} }
			ticks := if actor.id == 'viewer' { ['read'] } else { ['read', 'send'] }
			return SessionAccess{1, 'agent', ticks, false}
		}
	}
	foreign := test_server(Options{})!
	defer { foreign.close() or {} }
	if _ := foreign.loopback(ListenerOptions{ sessions: [route] }) {
		assert false
	}
	site := h.loopback(ListenerOptions{ sessions: [route] })!
	params := json2.Any({
		'session': json2.Any('planning')
	})
	for id in ['guest', 'viewer', 'blocked'] {
		client := site.client('person', id)!
		if _ := client.hold_session('planning', object.name, 1, hash, params, []) {
			assert false
		}
		client.close()
	}
	assert starts.len == 0
	page := site.client('person', 'ann')!
	held := page.hold_session('planning', object.name, 1, hash, params, [])!
	assert starts.len > 0 && held.permissions == [0, 1]
	if _ := held.call(0, json2.null) {
		assert false
	}
	if _ := held.call(1, json2.null) {
		assert false
	}
	assert approvals.len == 0
	args := json2.Any({
		'product':   json2.Any('billing')
		'session':   'other'
		'callerKey': 'server'
		'tick':      'spawn'
	})
	result := held.call(0, args)!.as_map()
	assert result.len == 5 && result['pid']!.int() > 0 && result['pid']!.int() != os.getpid()
	assert str_field(result, 'callerKey') == 'person:ann' && str_field(result, 'session') == 'planning'
	assert str_field(result, 'agentThing') == 'agent' && str_field(result, 'tick') == 'send'
	withdraw <- true
	if _ := held.call(0, args) {
		assert false
	}
	assert approvals.len == 4
	denied <- true
	if _ := held.updates() {
		assert false
	}
	before := starts.len
	if _ := page.hold_session('planning', object.name, 1, hash, params, []) {
		assert false
	}
	assert starts.len == before
	page.close()
	h.close()!
	loader.close_checked()!
	println('Separate V worker verified the delegated caller. Three denied holds launched no worker and a revoked result stayed private.')
}
