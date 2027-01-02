module testing

import hashish.internal.model
import json2
import os
import time

struct WorkerCases {
	revision     string
	worker_cases []WorkerCase
}

struct WorkerCase {
	title   string
	refused bool
	rows    [][]string
}

const billing_entry = 'plugins/billing'
const billing_messages = 'modules/messages'
const billing_copy = 'modules/copybook'

fn compiler_tree() !Tree {
	tree := make_tree()!
	root := tree.dirs.root
	texts := {
		'plugins/billing/plugin.json': $embed_file('@VMODROOT/examples/vroom/compiled-facets/plugins/billing/plugin.json').to_string()
		'plugins/billing/worker.v':    $embed_file('@VMODROOT/examples/vroom/compiled-facets/plugins/billing/worker.v').to_string()
		'plugins/billing/server.v':    $embed_file('@VMODROOT/examples/vroom/compiled-facets/plugins/billing/server.v').to_string()
		'modules/messages/labels.v':   'module messages\nimport modules.copybook as text\npub fn status() string { return text.status() }\n'
		'modules/copybook/labels.v':   $embed_file('@VMODROOT/examples/vroom/compiled-facets/modules/messages/labels.v').to_string().replace('module messages', 'module copybook')
		'modules/copybook/status.txt': $embed_file('@VMODROOT/examples/vroom/compiled-facets/modules/messages/status.txt').to_string()
	}
	for file, body in texts { put_source(os.join_path(root, file), body)! }
	return tree
}

fn compiler_options() FacetOptions {
	return FacetOptions{ import_roots: ['modules'] }
}

fn billing_tool() FacetTool {
	return FacetTool{
		name:        'inspect'
		replay_safe: true
		accept:      fn (args json2.Any) bool {
			return args is map[string]json2.Any && model.str_field(args.as_map(), 'product') == 'billing'
		}
	}
}

@[heap]
struct Grants {
mut:
	selected []FacetInput
	compile  bool = true
	publish  bool = true
	read     bool = true
	block_after_start bool
	started bool
	calls    int
	fail_at  int
}

fn (mut g Grants) decisions() FacetPermit {
	return fn [mut g] (access FacetAccess) i64 {
		if access.input !in g.selected { return 0 }
		if access.operation == 'compile' {
			if !g.compile || access.image != '' { return 0 }
		} else if !model.valid_digest(access.image) {
			return 0
		}
		if access.operation == 'start' && g.block_after_start { g.started = true }
		if access.operation == 'publish' && (!g.publish || (g.block_after_start && g.started)) { return 0 }
		if access.operation == 'member' && access.member == 'inspect' && !g.read { return 0 }
		if access.operation == 'command' {
			if access.actor.kind != 'person' || access.actor.id != 'casey' || access.member != 'review' {
				return 0
			}
			g.calls++
			if g.calls == g.fail_at { return 0 }
		}
		return time.now().unix() + 180
	}
}

fn (mut g Grants) checkout(root string, server bool) !FacetLoader {
	options := compiler_options()
	mut builds := []FacetBuild{}
	for input in facet_inputs(root, 'plugins', .plugins, options)! {
		if input.kind == 'server' && !server { continue }
		g.selected << input
		if input.kind == 'server' {
			builds << FacetBuild{ input: input, commands: ['review'] }
		} else {
			builds << FacetBuild{ input: input, tools: [billing_tool()], sections: true }
		}
	}
	return compiled_facets(root, 'plugins', .plugins, builds, g.decisions(), options)!
}

fn billing_request() json2.Any {
	return json2.Any({
		'product': json2.Any('billing')
	})
}

fn test_reviewed_v_facets_authorization_reload_and_restart() ! {
	tree := compiler_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	assert facet_dependencies(root, 'plugins', .plugins, compiler_options())!.map(it.path) == [
		billing_copy, billing_messages,
	]
	mut grants := &Grants{}
	loader := grants.checkout(root, true)!
	defer { loader.close() }
	grants.compile = false
	if _ := loader.server_plugin('billing') {
		assert false
	}
	grants.compile = true
	timer := time.new_stopwatch()
	plugin := loader.server_plugin('billing')!
	println('Built server and worker in ' + timer.elapsed().milliseconds().str() + ' ms')
	grants.compile = false
	grants.publish = false
	if _ := loader.server_plugin('billing') {
		assert false
	}
	if _ := test_server(Options{ plugins: [plugin] }) {
		assert false
	}
	grants.publish = true
	again := loader.server_plugin('billing')!
	assert again.name == 'ext.billing'
	worker := loader.plugin_facet('billing', 'worker')!
	first := test_plugin(worker, Facet{ kind: 'worker', session: 'review' })!
	defer { first.close() or {} }
	assert first.isolated_sections()!['billing'] == 'Hold for review'
	if _ := first.isolated_tool('inspect', 'op1', json2.null) {
		assert false
	}
	if _ := first.isolated_tool('other', 'op1', billing_request()) {
		assert false
	}
	paid := first.isolated_tool('inspect', 'op1', billing_request())!
	assert model.str_field(paid.as_map(), 'text') == 'Hold for review'
	grants.read = false
	if _ := first.isolated_tool('inspect', 'op2', billing_request()) {
		assert false
	}
	grants.read = true
	first.close()!
	assert !os.exists(first.runtime.dirs.root)
	host := test_server(Options{ plugins: [test_model_provider(), plugin] })!
	defer { host.close() or {} }
	reader := 'Bearer ' + host.token('person', 'reader')!
	if _ := host.command(reader, 'review', json2.null) {
		assert false
	}
	user := 'Bearer ' + host.token('person', 'casey')!
	grants.fail_at = 2
	if _ := host.command(user, 'review', json2.null) {
		assert false
	}
	assert grants.calls == 2
	value := host.command(user, 'review', json2.null)!
	assert model.str_field(value.as_map(), 'status') == 'Hold for review'
	println('Denied reader, suppressed revoked reply and retained the authorized command.')
	h := test_harness(host, HarnessOptions{ plugins: ['ext.billing'] })!
	call := call_answer('inspect', billing_request())!
	h.respond([call, 'First', call, 'Next'])!
	h.submit('hold', 'Check Billing')!
	h.step()!
	os.write_file(os.join_path(root, billing_copy, 'status.txt'), 'Cleared for release')!
	if _ := loader.apply_workers(host, 1, ['billing']) {
		assert false
	}
	assert loader.changed_inputs()! == ['modules/copybook/status.txt']
	grants.compile = true
	changed := grants.checkout(root, false)!
	defer { changed.close() }
	assert changed.apply_workers(host, 1, ['billing'])! == 2
	println('Published the reviewed worker edit after the original loader refused it.')
	changed.close_checked()!
	grants.compile = false
	mut refused := false
	h.reload_workers() or { refused = true }
	assert refused
	h.restart()!
	assert h.worker_revision()! == 1
	assert h.settle('hold')! == 'First'
	println('Settled the pending request on the original worker.')
	assert h.results()!.last().text == 'Hold for review'
	h.reload_workers()!
	assert h.worker_revision()! == 2
	assert h.ask('Recheck Billing')! == 'Next'
	assert h.results()!.last().text == 'Cleared for release'
	assert h.sections()!['billing'] == 'Cleared for release'
	// Only the worker has changed. The pinned server is independent.
	prior := host.command(user, 'review', json2.null)!
	assert model.str_field(prior.as_map(), 'status') == 'Hold for review'
	assert host.server_revision('ext.billing')! == 1
	// No linked factory, stale checkout or different directory may
	// take the place of an approved native executable.
	if _ := host.apply_server('ext.billing', 1, fn (_ Runtime) !ServerFacet {
		assert false
		return error(unavailable)
	}) { assert false }
	if _ := loader.apply_server(host, 1, 'billing') { assert false }
	foreign := compiler_tree()!
	defer { foreign.remove() or {} }
	elsewhere := grants.checkout(foreign.dirs.root, true)!
	defer { elsewhere.close() }
	if _ := elsewhere.apply_server(host, 1, 'billing') { assert false }
	grants.compile = true
	reviewed := grants.checkout(root, true)!
	defer { reviewed.close() }
	if _ := reviewed.apply_server(host, 2, 'billing') { assert false }
	if _ := reviewed.apply_server(host, 1, 'absent') { assert false }
	// This build is approved and compiles. Its enlarged command table
	// still cannot replace a server that only exposes review.
	inputs := facet_inputs(root, 'plugins', .plugins, compiler_options())!
	expanded := FacetBuild{
		input: inputs.filter(it.kind == 'server')[0]
		commands: ['review', 'extra']
	}
	wider := compiled_facets(root, 'plugins', .plugins, [expanded], grants.decisions(), compiler_options())!
	defer { wider.close() }
	_ := wider.plugin_facet('billing', 'server')!
	if _ := wider.apply_server(host, 1, 'billing') { assert false }
	println('Rejected an approved build with an extra command.')
	// Denial after the child starts must reap only the candidate.
	grants.block_after_start = true
	if _ := reviewed.apply_server(host, 1, 'billing') { assert false }
	assert grants.started
	grants.block_after_start = false
	grants.compile = false
	assert host.server_revision('ext.billing')! == 1
	kept := host.command(user, 'review', json2.null)!
	assert model.str_field(kept.as_map(), 'status') == 'Hold for review'
	// Reuse the reviewed candidate after revocation. This must also
	// publish on Windows with the compiler's default target flags.
	revision := reviewed.apply_server(host, 1, 'billing') or {
		return error('Reviewed Billing server replacement failed after grant restoration')
	}
	assert revision == 2
	assert host.server_revision('ext.billing')! == revision
	if _ := reviewed.apply_server(host, 2, 'billing') { assert false }
	reviewed.close_checked()!
	if _ := host.command(reader, 'review', json2.null) { assert false }
	current := host.command(user, 'review', json2.null)!
	assert model.str_field(current.as_map(), 'status') == 'Cleared for release'
	println('Billing stayed on Hold for review after revocation, then switched to Cleared for release.')
	h.close()!
	next := host.restart()!
	println('Restarted the server with a new sign-in boundary.')
	defer { next.close() or {} }
	if _ := next.command(user, 'review', json2.null) {
		assert false
	}
	assert next.server_revision('ext.billing')! == 2
	fresh := 'Bearer ' + next.token('person', 'casey')!
	reopened := next.command(fresh, 'review', json2.null)!
	assert model.str_field(reopened.as_map(), 'status') == 'Cleared for release'
	other := test_harness(next, HarnessOptions{ plugins: ['billing'] })!
	other.respond([call, 'Reopened'])!
	assert other.ask('Check restored worker')! == 'Reopened'
	assert other.results()!.last().text == 'Cleared for release'
	next.close()!
	assert !os.exists(next.runtime.dirs.root)
	println('The pending turn kept its first V worker. The next turn and restarted server used the new asset.')
}

fn test_build_errors_are_scoped_and_do_not_escape() ! {
	tree := compiler_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	put_source(os.join_path(root, 'plugins', 'broken', 'plugin.json'),
		'{"name":"ext.broken","title":"Broken","description":"Private test","version":"1"}')!
	put_source(os.join_path(root, 'plugins', 'broken', 'worker.v'),
		'module main\nimport absent_private_module\nfn main() { absent_private_module.run() }\n')!
	trace := json2.decode[WorkerCases]($embed_file('@VMODROOT/hashish/testing/testdata/pi-facet-loading.json').to_string())!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.worker_cases.len == 3 && !trace.worker_cases[0].refused
	os.mv(os.join_path(root, 'plugins', 'billing'), os.join_path(root, 'plugins', 'dir'))!
	opts := compiler_options()
	mut grants := &Grants{}
	mut builds := []FacetBuild{}
	for input in facet_inputs(root, 'plugins', .plugins, opts)! {
		if input.kind != 'worker' { continue }
		grants.selected << input
		builds << FacetBuild{ input: input, tools: [billing_tool()], sections: true }
	}
	loader := compiled_facets(root, 'plugins', .plugins, builds, grants.decisions(), opts)!
	defer { loader.close() }
	rows := loader.worker_scripts()!
	assert rows.map([it.input.folder, it.built]) == trace.worker_cases[0].rows
	assert rows[0].plugin == none && rows[1].plugin != none
	assert loader.changed_inputs()!.len == 0
	assert loader.state.ready.len == 1 && loader.state.busy.len == 0
	mut failed := false
	loader.plugin_facet('broken', 'worker') or {
		failed = true
		assert err.msg() == unavailable
	}
	assert failed
	os.rm(os.join_path(root, 'plugins', 'broken', 'plugin.json'))!
	if _ := loader.worker_scripts() {
		assert false
	}
	assert trace.worker_cases[1].refused
	loader.close_checked()!
	if _ := facet_inputs(root, 'missing', .plugins) {
		assert false
	}
	assert trace.worker_cases[2].refused
	println('Matched three Pi workerScripts cases with real V compiler success and failure, invalid manifest and absent root.')
}

fn test_compiler_rejects_ambiguous_or_unapproved_plans() ! {
	tree := compiler_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	opts := compiler_options()
	inputs := facet_inputs(root, 'plugins', .plugins, opts)!
	assert inputs.len == 2
	worker := inputs.filter(it.kind == 'worker')[0]
	api := inputs.filter(it.kind == 'server')[0]
	mut grants := &Grants{}
	tool := billing_tool()
	for bad in [
		FacetBuild{ input: api, tools: [tool] },
		FacetBuild{ input: api, commands: ['review', 'review'] },
		FacetBuild{ input: worker, tools: [tool, tool] },
		FacetBuild{ input: worker, tools: [FacetTool{ ...tool, replay_safe: false }] },
		FacetBuild{ input: worker, tools: [FacetTool{ ...tool, name: 'sections' }], sections: true },
		FacetBuild{ input: worker, commands: ['review'] },
		FacetBuild{ input: FacetInput{ ...worker, digest: model.sha('altered') }, sections: true },
	] {
		if _ := compiled_facets(root, 'plugins', .plugins, [bad], grants.decisions(), opts) {
			assert false
		}
	}
	input := os.join_path(root, billing_entry, 'worker.v')
	scan := scan_checkout(root, 'plugins', .plugins, opts)!
	os.write_file(input, 'module edited\n')!
	if _ := scan.build_inputs(root, worker) {
		assert false
	}
}
