module testing

import json2
import os
import sync
import time

struct LoaderTrace {
	revision string
	listings []ListingTrace
	calls    []BuildTrace
	changes  []InputTrace
	imports  []InputTrace
	marks []FolderMark
	worker_cases []BuildOutcome
	root_cases []BuiltinTrace
}

struct BuildOutcome {
	title   string
	refused bool
	rows    [][]string
}

struct InputTrace {
	action  string
	file    string
	changed []string
}

struct ListingTrace {
	entries  []string
	accepted bool
	names    []string
}

struct BuildTrace {
	folder string
	kind   string
	scope  string
	fail   bool
	pair   bool
	name   string
	builds []string
}

fn loader_trace() !LoaderTrace {
	trace := json2.decode[LoaderTrace]($embed_file('@VMODROOT/hashish/testing/testdata/pi-facet-loading.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return trace
}

fn write_native(dir string, name string, kinds []string) ! {
	os.mkdir_all(dir)!
	os.write_file(os.join_path(dir, 'plugin.json'), json2.encode({
		'name':        name
		'title':       name
		'description': 'Vroom test fixture'
		'version':     '1'
	}))!
	for kind in kinds {
		os.write_file(os.join_path(dir, kind + '.v'), 'module fixture\n\npub fn ' + kind + '() string { return "one" }\n')!
	}
}

fn loader_tree() !Tree {
	tree := make_tree()!
	root := tree.dirs.root
	suite := os.join_path(root, 'fixtures', '@acme', 'suite')
	for name in ['stats', 'polls'] {
		write_native(os.join_path(suite, name), 'acme.' + name, ['worker', 'server'])!
	}
	os.write_file(os.join_path(suite, 'shared.v'), 'module shared\n')!
	os.write_file(os.join_path(suite, 'package.json'), '{"chord":{"plugins":["polls","stats"]}}')!
	write_native(os.join_path(root, 'builtins', 'overview'), 'pi.overview', ['server'])!
	write_native(os.join_path(root, 'standalone'), 'demo.single', ['server'])!
	return tree
}

@[heap]
struct BuildLog {
	gate &sync.Mutex = sync.new_mutex()
mut:
	builds []string
	fail   bool
}

fn linked_worker(_ Runtime) !WorkerFacet {
	return WorkerFacet{ close: fn () ! {} }
}

fn (mut log BuildLog) link(source FacetInput) LinkedFacet {
	return LinkedFacet{
		input: source
		build: fn [source, mut log] () !Plugin {
			log.gate.lock()
			log.builds << source.folder + ' ' + source.kind
			fail := log.fail
			log.gate.unlock()
			if fail { return error('private failure details') }
			if source.kind == 'worker' {
				return Plugin{ name: source.name, worker: linked_worker }
			}
			return Plugin{ name: source.name }
		}
	}
}

fn (mut log BuildLog) loader(root string, dir string, layout FacetLayout) !FacetLoader {
	mut links := []LinkedFacet{}
	for input in facet_inputs(root, dir, layout)! { links << log.link(input) }
	return facet_loader(root, dir, layout, links)!
}

fn test_repository_selection_uses_pinned_chord_names() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	suite := os.join_path(root, 'fixtures', '@acme', 'suite')
	trace := loader_trace()!
	assert trace.listings.len == 5
	for row in trace.listings {
		os.write_file(os.join_path(suite, 'package.json'), json2.encode({
			'chord': {
				'plugins': row.entries
			}
		}))!
		inputs := facet_inputs(root, 'fixtures', .plugins) or {
			assert !row.accepted && err.msg() == unavailable
			continue
		}
		assert row.accepted
		assert inputs.filter(it.kind == 'worker').map(it.folder) == row.names
		assert inputs.all(it.repository == '@acme/suite')
	}
}

fn loader_request(loader FacetLoader, step BuildTrace) bool {
	plug := loader.plugin_facet(step.folder, step.kind) or {
		return step.name == '' && err.msg() == unavailable
	}
	return step.name == step.folder && plug.name != '' && (step.kind == 'worker') == (plug.worker != none)
}

fn test_pinned_cache_load_concurrency_and_failure_retry() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	for plugin in ['polls', 'stats'] {
		os.write_file(os.join_path(root, 'fixtures', '@acme', 'suite', plugin, 'web.v'), 'module main\nfn main() {}\n')!
	}
	mut log := &BuildLog{}
	regular := log.loader(root, 'fixtures', .plugins)!
	shipped := log.loader(root, 'builtins', .builtins)!
	lone := log.loader(root, 'standalone', .standalone)!
	defer {
		regular.close()
		shipped.close()
		lone.close()
	}
	trace := loader_trace()!
	assert trace.calls.len == 16
	mut count := 0
	for row in trace.calls {
		loader := match row.scope {
			'plugins' { regular }
			'builtins' { shipped }
			'standalone' { lone }
			else { return error('Unknown fixture') }
		}
		log.fail = row.fail
		if row.pair {
			first := spawn loader_request(loader, row)
			second := spawn loader_request(loader, row)
			one := first.wait()
			two := second.wait()
			assert one && two
		} else {
			assert loader_request(loader, row)
		}
		assert log.builds == row.builds
		count += log.builds.len
		log.builds.clear()
	}
	assert count == 10
	rows := regular.worker_scripts()!
	assert rows.map(it.input.folder) == ['@acme/suite/polls', '@acme/suite/stats']
	mut plugins := [test_model_provider()]
	for row in rows {
		assert row.built == 'script'
		plugins << row.plugin or { return error('Missing script') }
	}
	s := test_server(Options{ plugins: plugins })!
	defer { s.close() or {} }
	assert worker_scripts(s, ['@acme/suite'])! == ['acme.polls', 'acme.stats']
	h := test_harness(s, HarnessOptions{ plugins: ['@acme/suite'] })!
	h.restart()!
	assert h.worker_versions()! == {
		'acme.polls': 1
		'acme.stats': 1
	}
	regular.close()
	if _ := regular.worker_scripts() {
		assert false
	}
	if _ := regular.plugin_facet('@acme/suite/polls', 'worker') {
		assert false
	}
	println('Compared 5 pinned listings and 16 facet calls, including 10 builds.')
}

fn test_edited_shared_files_and_unregistered_workers_refuse_stale_builds() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	suite := os.join_path(root, 'fixtures', '@acme', 'suite')
	write_native(os.join_path(root, 'fixtures', 'other'), 'demo.other', ['worker'])!
	mut log := &BuildLog{}
	loader := log.loader(root, 'fixtures', .plugins)!
	defer { loader.close() }
	initial := loader.worker_scripts()!
	assert initial.map(it.built) == ['script', 'script', 'script']
	for _ in 0 .. 3 {
		assert loader.worker_scripts()!.len == 3
	}
	assert log.builds.len == 3
	os.write_file(os.join_path(suite, 'polls', 'worker.v'), 'module fixture\n')!
	assert loader.worker_scripts()!.map(it.built) == ['failed', 'script', 'script']
	os.write_file(os.join_path(suite, 'shared.v'), 'module edited\n')!
	assert loader.worker_scripts()!.map(it.built) == ['failed', 'failed', 'script']
	assert log.builds.len == 3
	changed := log.loader(root, 'fixtures', .plugins)!
	defer { changed.close() }
	assert changed.worker_scripts()!.map(it.built) == ['script', 'script', 'script']
	os.rm(os.join_path(suite, 'stats', 'plugin.json'))!
	if _ := changed.worker_scripts() {
		assert false
	}
}

fn test_facet_rejects_an_edit_in_setup_and_another_plugins_claim() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	source := facet_inputs(root, 'standalone', .standalone)!.first()
	wrong := LinkedFacet{source, fn () !Plugin { return Plugin{ name: 'demo.other' } }}
	bad := facet_loader(root, 'standalone', .standalone, [wrong])!
	defer { bad.close() }
	if _ := bad.plugin_facet('standalone', 'server') {
		assert false
	}
	if _ := facet_loader(root, 'standalone', .standalone, [wrong, wrong]) {
		assert false
	}
	edited := LinkedFacet{source, fn [root] () !Plugin {
		os.write_file(os.join_path(root, 'standalone', 'server.v'), 'module edited\n')!
		return Plugin{ name: 'demo.single' }
	}}
	loader := facet_loader(root, 'standalone', .standalone, [edited])!
	defer { loader.close() }
	if _ := loader.plugin_facet('standalone', 'server') {
		assert false
	}
	if _ := facet_loader(root, 'standalone', .standalone, [edited]) {
		assert false
	}
	if _ := facet_inputs(root, '../standalone', .standalone) {
		assert false
	}
	if _ := facet_inputs(root, 'builtins', .plugins) {
		assert false
	}
	if _ := facet_inputs(root, 'missing', .plugins) {
		assert false
	}
	os.write_file(os.join_path(root, 'standalone', 'server.ts'), '// ambiguous')!
	if _ := facet_inputs(root, 'standalone', .standalone) {
		assert false
	}
}

fn test_reviewed_edit_reaches_the_running_worker_only_after_apply() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	mut log := &BuildLog{}
	checkout := log.loader(root, 'fixtures', .plugins)!
	defer { checkout.close() }
	dir := '@acme/suite/polls'
	original := checkout.plugin_facet(dir, 'worker')!
	server := test_server(Options{ plugins: [test_model_provider(), original] })!
	defer { server.close() or {} }
	h := test_harness(server, HarnessOptions{ plugins: ['@acme/suite'] })!
	os.write_file(os.join_path(root, 'fixtures', '@acme', 'suite', 'polls', 'worker.v'), 'module edited\n')!
	if _ := checkout.apply_workers(server, 1, [dir]) {
		assert false
	}
	inputs := facet_inputs(root, 'fixtures', .plugins)!
	source := inputs.filter(it.folder == dir && it.kind == 'worker')[0]
	reviewed := LinkedFacet{source, fn () !Plugin {
		return Plugin{
			name:   'acme.polls'
			worker: fn (_ Runtime) !WorkerFacet {
				return WorkerFacet{ sections: {
					'revision': 'reviewed'
				}, close: fn () ! {} }
			}
		}
	}}
	newer := facet_loader(root, 'fixtures', .plugins, [reviewed])!
	defer { newer.close() }
	if _ := newer.apply_workers(server, 1, [dir, '@acme/suite/stats']) {
		assert false
	}
	assert server.worker_revision()! == 1
	assert newer.apply_workers(server, 1, [dir])! == 2
	assert h.worker_revision()! == 1
	h.reload_workers()!
	h.respond(['Updated'])!
	assert h.ask('Inspect')! == 'Updated'
	assert h.sections()!['revision'] == 'reviewed'
	h.restart()!
	assert h.worker_versions()!['acme.polls'] == 2
}

fn test_invalid_and_oversized_local_modules_cannot_be_linked() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	dir := os.join_path(root, 'standalone')
	os.write_file(os.join_path(dir, 'extra.v'), 'a'.repeat(65537))!
	if _ := facet_inputs(root, 'standalone', .standalone) {
		assert false
	}
	os.rm(os.join_path(dir, 'extra.v'))!
	$if !windows {
		os.symlink(os.join_path(dir, 'server.v'), os.join_path(dir, 'link.v'))!
		if _ := facet_inputs(root, 'standalone', .standalone) {
			assert false
		}
	}
}

fn test_checkout_binds_nested_modules_and_tracks_only_affected_workers() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	suite := os.join_path(root, 'fixtures', '@acme', 'suite')
	own := os.join_path(suite, 'polls', 'internal', 'codec')
	common := os.join_path(suite, 'helpers', 'internal', 'wire')
	for dir in [own, common] {
		os.mkdir_all(dir)!
		os.write_file(os.join_path(dir, 'schema.v'), 'module schema\n')!
	}
	mut log := &BuildLog{}
	loader := log.loader(root, 'fixtures', .plugins)!
	defer { loader.close() }
	assert loader.worker_scripts()!.map(it.built) == ['script','script']
	leaf := os.join_path(own, 'schema.v')
	os.write_file(leaf, 'module edited\n')!
	assert loader.worker_scripts()!.map(it.built) == ['failed','script']
	os.write_file(leaf, 'module schema\n')!
	assert loader.worker_scripts()!.map(it.built) == ['script','script']
	os.write_file(os.join_path(own,'plugin.json'), '{}')!
	assert loader.worker_scripts()!.map(it.built) == ['failed','script']
	os.rm(os.join_path(own,'plugin.json'))!
	os.write_file(os.join_path(common,'v.mod'), 'Module { name: "wire" }')!
	assert loader.worker_scripts()!.map(it.built) == ['failed','failed']
	os.rm(os.join_path(common,'v.mod'))!
	os.rm(os.join_path(common,'schema.v'))!
	assert loader.worker_scripts()!.map(it.built) == ['failed','failed']
	os.write_file(os.join_path(common,'schema.v'), 'module schema\n')!
	assert loader.worker_scripts()!.map(it.built) == ['script','script']
	assert log.builds.len == 2
}

fn test_checkout_rechecks_nested_inputs_before_publishing_a_build() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	nested := os.join_path(root,'standalone','parser','tokens')
	os.mkdir_all(nested)!
	leaf := os.join_path(nested,'model.v')
	os.write_file(leaf,'module helper\n')!
	raw := facet_inputs(root,'standalone',.standalone)![0]
	loader := facet_loader(root,'standalone',.standalone, [LinkedFacet{
		input: raw
		build: fn [leaf] () !Plugin {
			os.write_file(leaf,'module changed\n')!
			return Plugin{name:'demo.single'}
		}
	}])!
	defer { loader.close() }
	if _ := loader.plugin_facet('standalone','server') { assert false }
	os.write_file(leaf,'module helper\n')!
	if _ := loader.plugin_facet('standalone','server') { assert false }
	os.write_file(leaf,'x'.repeat(65537))!
	if _ := facet_inputs(root,'standalone',.standalone) { assert false }
	$if !windows {
		os.rm(leaf)!
		os.symlink(os.join_path(root,'standalone','server.v'),leaf)!
		if _ := facet_inputs(root,'standalone',.standalone) { assert false }
		os.rm(leaf)!
		os.symlink(os.join_path(root,'fixtures'),os.join_path(nested,'linked'))!
		if _ := facet_inputs(root,'standalone',.standalone) { assert false }
	}
}

fn test_measure_nested_cache_revalidation() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	common := os.join_path(root,'fixtures','@acme','suite','shared','internal','codec')
	os.mkdir_all(common)!
	for i in 0 .. 8 {
		os.write_file(os.join_path(common,'input_' + i.str() + '.v'), 'module codec\n')!
	}
	mut log := &BuildLog{}
	loader := log.loader(root,'fixtures',.plugins)!
	defer { loader.close() }
	mut times := []i64{}
	for i in 0 .. 33 {
		sw := time.new_stopwatch()
		rows := loader.worker_scripts()!
		elapsed := sw.elapsed().nanoseconds()
		assert rows.map(it.built) == ['script','script']
		if i >= 3 { times << elapsed }
	}
	assert log.builds.len == 2
	println(json2.encode({'nested_revalidation_ns':times}))
}

fn fixture_bytes(file string, edited bool) []u8 {
	if file.ends_with('.v') {
		return if edited { 'module changed\n'.bytes() } else { 'module fixture\n'.bytes() }
	}
	return [u8(0), 255, 0, if edited { u8(12) } else { u8(11) }]
}

fn test_pinned_changed_inputs_audit_only_successfully_kept_builds() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	polls := '@acme/suite/polls'
	stats := '@acme/suite/stats'
	write_native(os.join_path(root, 'fixtures', 'declined'), 'demo.declined', ['worker'])!
	mut paths := map[string]string{}
	for name in ['fixtures/' + polls + '/theme.css',
		'fixtures/' + polls + '/node_modules/example/value.v', 'modules/locale/labels.bin',
		'fixtures/' + stats + '/worker.v', 'fixtures/declined/worker.v'] {
		dest := os.join_path(root, name)
		os.mkdir_all(os.dir(dest))!
		os.write_file_array(dest, fixture_bytes(name, false))!
		paths[name] = dest
	}
	opts := FacetOptions{dependencies: [FacetDependency{folder: polls, path: 'modules/locale'}]}
	mut log := &BuildLog{}
	mut links := []LinkedFacet{}
	for input in facet_inputs(root, 'fixtures', .plugins, opts)! {
		links << log.link(input)
	}
	loader := facet_loader(root, 'fixtures', .plugins, links, opts)!
	defer { loader.close() }
	loader.plugin_facet(polls, 'server')!
	loader.plugin_facet(polls, 'server')!
	loader.plugin_facet(stats, 'worker')!
	log.fail = true
	if _ := loader.plugin_facet('declined', 'worker') { assert false }
	assert log.builds.len == 3
	trace := loader_trace()!
	assert trace.changes.len == 11
	for step in trace.changes {
		dest := paths[step.file] or { return error('Unexpected input') }
		match step.action {
			'delete' { os.rm(dest)! }
			'edit', 'restore' { os.write_file_array(dest, fixture_bytes(step.file, step.action == 'edit'))! }
			'check' {}
			else { return error('Unexpected action') }
		}
		assert loader.changed_inputs()! == step.changed
	}
	loader.close_checked()!
	if _ := loader.changed_inputs() { assert false }
	println('Matched 11 pinned Chord input checks for kept, failed, changed, missing and restored files.')
}

fn test_binary_assets_and_external_inputs_only_invalidate_consumers() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	polls := '@acme/suite/polls'
	stats := '@acme/suite/stats'
	assets := os.join_path(root, 'modules', 'messages', 'locale')
	os.mkdir_all(assets)!
	leaf := os.join_path(assets, 'strings.dat')
	os.write_file_array(leaf, fixture_bytes(leaf, false))!
	header := os.join_path(root, 'fixtures', '@acme', 'suite', 'stats', 'helper.h')
	os.write_file(header, '#define VERSION 1')!
	mut deps := [FacetDependency{folder: polls, path: 'modules/messages'}]
	mut links := []LinkedFacet{}
	mut log := &BuildLog{}
	for input in facet_inputs(root, 'fixtures', .plugins, dependencies: deps)! {
		links << log.link(input)
	}
	// A different dependency selection cannot reuse another checkout's approval.
	if _ := facet_loader(root, 'fixtures', .plugins, links) { assert false }
	loader := facet_loader(root, 'fixtures', .plugins, links, dependencies: deps)!
	defer { loader.close() }
	deps[0] = FacetDependency{folder: stats, path: 'modules/messages'}
	assert loader.worker_scripts()!.map(it.built) == ['script', 'script']
	os.write_file_array(leaf, fixture_bytes(leaf, true))!
	assert loader.worker_scripts()!.map(it.built) == ['failed', 'script']
	assert loader.changed_inputs()! == ['modules/messages/locale/strings.dat']
	os.write_file_array(leaf, fixture_bytes(leaf, false))!
	assert loader.worker_scripts()!.map(it.built) == ['script', 'script']
	os.write_file(header, '#define VERSION 2')!
	assert loader.worker_scripts()!.map(it.built) == ['script', 'failed']
	os.write_file(os.join_path(assets, 'additional.json'), '{}')!
	assert loader.worker_scripts()!.map(it.built) == ['failed', 'failed']
	assert log.builds.len == 2
	// The exit audit compares recorded paths. Full rescans above also detect new paths.
	expected := 'fixtures/@acme/suite/stats/helper.h'
	assert loader.changed_inputs()! == [expected]
	mut refused := false
	loader.close_checked() or {
		refused = true
		assert err.msg() == 'Plugin inputs changed: ' + expected
	}
	assert refused
	if _ := loader.plugin_facet(stats, 'worker') { assert false }
}

fn test_no_implicit_or_unsafe_external_reads() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	dir := os.join_path(root, 'dependencies')
	os.mkdir_all(dir)!
	leaf := os.join_path(dir, 'input.v')
	os.write_file_array(leaf, [u8(0xff)])!
	dep := FacetDependency{folder: 'standalone', path: 'dependencies'}
	// Invalid V source in an unrelated folder is never read.
	assert facet_inputs(root, 'standalone', .standalone)!.len == 1
	if _ := facet_inputs(root, 'standalone', .standalone, dependencies: [dep]) { assert false }
	os.rm(leaf)!
	for path in ['../dependencies', '/dependencies', 'dependencies/..', 'dependencies\\other',
		'dependencies/.git', 'missing', 'standalone', 'standalone/inner', 'CON'] {
		if _ := facet_inputs(root, 'standalone', .standalone, dependencies: [
			FacetDependency{folder: 'standalone', path: path},
		]) { assert false }
	}
	if _ := facet_inputs(root, 'standalone', .standalone, dependencies: [dep, dep]) { assert false }
	if _ := facet_inputs(root, 'standalone', .standalone, dependencies: [
		FacetDependency{folder: 'absent', path: 'dependencies'},
	]) { assert false }
	blob := os.join_path(dir, 'payload')
	os.write_file(blob, 'a'.repeat(65536))!
	assert facet_inputs(root, 'standalone', .standalone, dependencies: [dep])!.len == 1
	os.write_file(blob, 'a'.repeat(65537))!
	if _ := facet_inputs(root, 'standalone', .standalone, dependencies: [dep]) { assert false }
	$if !windows {
		os.rm(blob)!
		os.symlink(os.join_path(root, 'standalone', 'server.v'), blob)!
		if _ := facet_inputs(root, 'standalone', .standalone, dependencies: [dep]) { assert false }
	}
}

fn test_an_asset_changed_during_build_is_never_kept() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	asset := os.join_path(root, 'standalone', 'shader.bin')
	os.write_file_array(asset, fixture_bytes(asset, false))!
	input := facet_inputs(root, 'standalone', .standalone)![0]
	loader := facet_loader(root, 'standalone', .standalone, [LinkedFacet{
		input: input
		build: fn [asset] () !Plugin {
			os.write_file_array(asset, fixture_bytes(asset, true))!
			return Plugin{name: 'demo.single'}
		}
	}])!
	defer { loader.close() }
	if _ := loader.plugin_facet('standalone', 'server') { assert false }
	assert loader.changed_inputs()!.len == 0
	loader.close_checked()!
}

fn test_a_later_factory_cannot_return_a_stale_batch() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	file := os.join_path(root, 'fixtures', '@acme', 'suite', 'polls', 'theme.css')
	os.write_file(file, 'original')!
	mut links := []LinkedFacet{}
	mut log := &BuildLog{}
	for input in facet_inputs(root, 'fixtures', .plugins)! {
		if input.kind != 'worker' { continue }
		if input.name == 'acme.polls' {
			links << log.link(input)
			continue
		}
		links << LinkedFacet{
			input: input
			build: fn [file] () !Plugin {
				os.write_file(file, 'edited')!
				return Plugin{name: 'acme.stats', worker: linked_worker}
			}
		}
	}
	loader := facet_loader(root, 'fixtures', .plugins, links)!
	defer { loader.close() }
	loader.plugin_facet('@acme/suite/polls', 'worker')!
	if _ := loader.worker_scripts() { assert false }
	assert loader.changed_inputs()! == ['fixtures/@acme/suite/polls/theme.css']
	os.write_file(file, 'original')!
	assert loader.worker_scripts()!.map(it.built) == ['script', 'script']
	assert log.builds.len == 1
	loader.close_checked()!
}

struct BuiltinTrace {
	present bool
	leave []string
	refused bool
	folders []string
	omitted []string
}

fn test_rediscovered_builtin_checkout_and_omitted_manifest_names() ! {
	tree := make_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	for folder in ['chrome', 'preferences', 'runner'] {
		write_native(os.join_path(root, 'copy', folder), 'pi.' + folder, ['server'])!
	}
	mut log := &BuildLog{}
	loader := log.loader(root, 'copy', .builtins)!
	defer { loader.close() }
	trace := loader_trace()!
	assert trace.root_cases.len == 10
	assert loader.built_in_plugin('chrome')! == 'chrome'
	assert loader.built_in_plugin('runner')! == 'runner'
	for unknown in ['../chrome', 'unknown', 'pi.runner'] {
		if _ := loader.built_in_plugin(unknown) { assert false }
	}
	mut dropped := false
	for step in trace.root_cases {
		if !step.present && !dropped {
			os.rmdir_all(os.join_path(root, 'copy', 'runner'))!
			if _ := loader.built_in_plugin('runner') { assert false }
			dropped = true
		}
		builds := log.builds.len
		if result := loader.builtins(step.leave) {
			assert !step.refused
			assert result.folders == step.folders
			assert result.omitted == step.omitted
			assert log.builds.len == builds
			host := loader.test_server(Options{ leave_out: step.leave, plugins: [test_model_provider()] })!
			mut expected := step.folders.map('pi.' + it)
			expected << 'pi.test-model-provider'
			assert host.instance.plan.plugins.map(it.name) == expected
			host.close()!
		} else {
			assert step.refused
			if _ := loader.test_server(Options{ leave_out: step.leave }) { assert false }
			assert log.builds.len == builds
		}
	}
	assert log.builds == ['chrome server', 'preferences server', 'runner server']
	if _ := loader.test_server(Options{ built_in: [Plugin{ name: 'other' }] }) { assert false }
	assert loader.changed_inputs()!.len == 2
	println('Matched ten Pi built-in root cases, including a removed worker folder and unknown exclusions.')
}

fn test_excluded_builtin_is_never_built_and_a_replacement_keeps_its_own_identity() ! {
	tree := make_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	write_native(os.join_path(root, 'copy', 'chrome'), 'pi.chrome', ['server'])!
	write_native(os.join_path(root, 'copy', 'preferences'), 'pi.preferences', ['server'])!
	mut log := &BuildLog{}
	mut links := []LinkedFacet{}
	for input in facet_inputs(root, 'copy', .builtins)! {
		if input.folder == 'preferences' { links << log.link(input) }
	}
	loader := facet_loader(root, 'copy', .builtins, links)!
	defer { loader.close() }
	if _ := loader.test_server(Options{}) { assert false }
	host := loader.test_server(Options{
		leave_out: ['chrome']
		plugins: [Plugin{ name: 'pi.chrome', repository: 'shipped' }]
	})!
	defer { host.close() or {} }
	assert log.builds == ['preferences server']
	assert host.instance.plan.plugins.last().repository == 'shipped'
	os.write_file(os.join_path(root, 'copy', 'chrome', 'server.v'), 'module unused\n')!
	loader.close_checked()!
}

fn test_discovered_imports_match_chord_audit_and_only_rebuild_consumers() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	polls := '@acme/suite/polls'
	stats := '@acme/suite/stats'
	entry := os.join_path(root, 'fixtures', polls, 'worker.v')
	os.write_file(entry, 'module main\nimport modules.messages as messages\nimport sdk.worker\n'
		+ 'import modules2.outside\n// import modules.unused\nconst hint = "import modules.unused"\n')!
	labels := 'modules/messages/labels.v'
	words := 'modules/locale/words.v'
	binary := 'modules/locale/names.bin'
	unrelated := 'modules/unused/other.v'
	// A diamond ending in a back edge is safe to inventory even when the
	// V compiler would reject the actual circular call graph.
	original := {
		labels: 'module messages\nimport modules.locale { title }\nimport modules.common\n'
		words: 'module locale\nimport modules.messages\nimport modules.common\n'
		binary: fixture_bytes(binary, false).bytestr()
		unrelated: 'module unused\nimport modules.offline\n'
		'modules/common/key.v': 'module common\n'
	}
	for name, body in original {
		put_source(os.join_path(root, name), body)!
	}
	mut roots := ['modules']
	opts := FacetOptions{ import_roots: roots }
	deps := facet_dependencies(root, 'fixtures', .plugins, opts)!
	assert deps.map(it.folder) == [polls, polls, polls]
	assert deps.map(it.path) == ['modules/common','modules/locale','modules/messages']
	scan := scan_checkout(root, 'fixtures', .plugins, opts)!
	poll := scan.facets.filter(it.folder == polls && it.kind == 'worker')[0]
	sibling := scan.facets.filter(it.folder == stats && it.kind == 'worker')[0]
	files := scan.build_inputs(root, poll)!
	assert binary in files && files[binary] == original[binary]
	assert unrelated !in files
	assert binary !in scan.build_inputs(root, sibling)!
	inputs := facet_inputs(root, 'fixtures', .plugins, opts)!
	assert inputs == facet_inputs(root, 'fixtures', .plugins, dependencies: deps)!
	assert inputs == facet_inputs(root, 'fixtures', .plugins, dependencies: deps, import_roots: roots)!
	mut links := []LinkedFacet{}
	mut log := &BuildLog{}
	for input in inputs { links << log.link(input) }
	loader := facet_loader(root, 'fixtures', .plugins, links, opts)!
	defer { loader.close() }
	roots[0] = 'outside'
	assert loader.worker_scripts()!.map(it.built) == ['script','script']
	trace := loader_trace()!
	assert trace.imports.len == 9
	for step in trace.imports {
		body := original[step.file] or { return error('Unexpected file') }
		dest := os.join_path(root, step.file)
		match step.action {
			'delete' { os.rm(dest)! }
			'edit' { os.write_file_array(dest, fixture_bytes(step.file, true))! }
			'restore' { os.write_file(dest, body)! }
			else { return error('Unexpected action') }
		}
		assert loader.changed_inputs()! == step.changed
		status := if step.changed.len == 0 { 'script' } else { 'failed' }
		assert loader.worker_scripts()!.map(it.built) == [status,'script']
	}
	assert log.builds.len == 2
	mut samples := []i64{}
	for n in 0 .. 33 {
		sw := time.new_stopwatch()
		rows := loader.worker_scripts()!
		elapsed := sw.elapsed().nanoseconds()
		assert rows.map(it.built) == ['script','script']
		if n >= 3 { samples << elapsed }
	}
	assert log.builds.len == 2
	loader.close_checked()!
	println(json2.encode({'import_revalidation_ns':samples}))
}

fn test_trusted_import_paths_and_missing_module_isolation() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	source := os.join_path(root, 'fixtures','@acme','suite','polls','worker.v')
	os.write_file(source,'module fixture\nimport modules.local\n')!
	opts := FacetOptions{import_roots: ['modules']}
	scan := scan_checkout(root,'fixtures',.plugins,opts)!
	missing := scan.facets.filter(it.unresolved)
	assert missing.len == 2 && missing.all(it.folder == '@acme/suite/polls')
	if _ := scan.build_inputs(root, missing[0]) { assert false }
	mut links := []LinkedFacet{}
	mut log := &BuildLog{}
	for input in facet_inputs(root,'fixtures',.plugins,opts)! { links << log.link(input) }
	loader := facet_loader(root,'fixtures',.plugins,links,opts)!
	defer { loader.close() }
	assert loader.worker_scripts()!.map(it.built) == ['failed','script']
	assert log.builds == ['@acme/suite/stats worker']
	if _ := facet_inputs(root,'fixtures',.plugins,dependencies:[FacetDependency{
		folder:'@acme/suite/polls', path:'modules/local'}]) { assert false }
	// A newly arrived module needs its own approval.
	target := os.join_path(root, 'modules', 'local', 'source.v')
	put_source(target,'module local\n')!
	valid := facet_inputs(root,'fixtures',.plugins,opts)!
	assert valid.all(!it.unresolved)
	assert loader.worker_scripts()!.map(it.built) == ['failed','script']
	assert log.builds.len == 1
	for bad in [[''],['.'],['..'],['../modules'],['modules/'],['/modules'],['modules//local'],
		['modules','Modules'],['modules','modules/local'],['fixtures'],['FIXTURES/foo'],['sdk'],
		['SDK/worker'],['.git'],['con'],['1test'],['pair-1'],['bad\\name']] {
		if _ := facet_inputs(root,'fixtures',.plugins,import_roots:bad) { assert false, bad.str() }
	}
	for name in ['modules', 'Modules.local','modules.CON','modules.1foo','modules.local\nimport modules.Local'] {
		os.write_file(source,'module fixture\nimport '+name+'\n')!
		if _ := facet_inputs(root,'fixtures',.plugins,opts) { assert false, name }
	}
	os.write_file(source,'module fixture\nimport modules.local\n')!
	$if !windows {
		os.rm(target)!
		os.symlink(source,target)!
		if _ := facet_inputs(root,'fixtures',.plugins,opts) { assert false }
		os.rm(target)!
		os.rmdir(os.dir(target))!
		os.symlink(os.dir(source),os.dir(target))!
		if _ := facet_inputs(root,'fixtures',.plugins,opts) { assert false }
	}
}

fn test_imports_share_a_bounded_queue_with_host_declarations() ! {
	tree := loader_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	entry := os.join_path(root,'standalone','server.v')
	mut text := 'module main\n'
	for i in 0 .. 64 {
		text += 'import modules.m'+i.str()+'\n'
	}
	os.write_file(entry,text+'import modules.m0\n')!
	opts := FacetOptions{import_roots:['modules']}
	assert facet_dependencies(root,'standalone',.standalone,opts)!.len == 64
	os.write_file(entry,text+'import modules.m64\n')!
	if _ := facet_inputs(root,'standalone',.standalone,opts) { assert false }
	// Shared code and a manually selected directory can each introduce
	// imports. Distinct consumer folders still get their own closure.
	os.write_file(os.join_path(root,'fixtures','@acme','suite','shared.v'),
		'module shared\nimport library.nested.info\n')!
	put_source(os.join_path(root,'library','nested','info','data.v'),'module info\n')!
	put_source(os.join_path(root,'host','links.v'),'module host\nimport library.nested.info\n')!
	assert facet_dependencies(root,'fixtures',.plugins,import_roots:['library/nested'],
		dependencies:[FacetDependency{folder:'@acme/suite/polls',path:'host'}])!.map(it.path) ==
		['host','library/nested/info','library/nested/info']
}
struct FolderMark {
	action string
	dirty []string
}

fn test_pinned_copy_contract_edit_marks_the_owner_and_importer() ! {
	tree := make_tree()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	dir := os.join_path(root, 'copy')
	for folder in ['auth', 'providers', 'runner'] {
		write_native(os.join_path(dir, folder), 'pi.' + folder, ['server'])!
	}
	private := os.join_path(dir, 'auth', 'server.v')
	prior := os.read_file(private)!
	contract := os.join_path(dir, 'auth', 'contracts', 'session', 'api.v')
	api := 'module session\npub const version = 1\n'
	put_source(contract, api)!
	os.write_file(os.join_path(dir, 'providers', 'server.v'),
		'module main\nimport copy.auth.contracts.session\n')!
	opts := FacetOptions{ import_roots: ['copy/auth/contracts'] }
	for root_name in ['copy', 'copy/auth', 'copy/auth/other', 'copy/unknown/contracts',
		'copy/auth/contracts/session', 'Copy/auth/contracts'] {
		if _ := facet_inputs(root, 'copy', .builtins, import_roots: [root_name]) {
			assert false, root_name
		}
	}
	// A non-built-in tree cannot grant sibling access by choosing this layout.
	if _ := facet_inputs(root, 'copy', .plugins, opts) { assert false }
	scan := scan_checkout(root, 'copy', .builtins, opts)!
	assert scan.dependencies.len == 1
	assert scan.dependencies[0].folder == 'providers'
	assert scan.dependencies[0].path == 'copy/auth/contracts/session'
	input := scan.facets.filter(it.folder == 'providers')[0]
	staged := scan.build_inputs(root, input)!
	assert staged['copy/auth/contracts/session/api.v'] == api
	assert 'copy/auth/server.v' !in staged && 'copy/auth/plugin.json' !in staged
	mut links := []LinkedFacet{}
	mut log := &BuildLog{}
	for entry in facet_inputs(root, 'copy', .builtins, opts)! { links << log.link(entry) }
	loader := facet_loader(root,'copy',.builtins,links,opts)!
	defer { loader.close() }
	trace := loader_trace()!
	assert trace.marks.len == 7
	for step in trace.marks {
		match step.action {
			'start' {
				assert loader.dirty_folders()!.len == 0 && log.builds.len == 0
				host := loader.test_server(Options{})!
				host.close()!
			}
			'contract' {
				os.write_file(contract,api+'// edited in the copy\n')!
				if _ := loader.plugin_facet('providers','server') { assert false }
				if _ := loader.test_server(Options{}) { assert false }
				loader.plugin_facet('runner','server')!
			}
			'restore' { os.write_file(contract,api)! }
			'private' {
				os.write_file(private,'module main\n')!
				loader.plugin_facet('providers','server')!
			}
			'add' {
				os.write_file(private,prior)!
				write_native(os.join_path(dir,'chrome'),'pi.chrome',['server'])!
			}
			'remove' {
				os.rmdir_all(os.join_path(dir, 'chrome'))!
				os.rmdir_all(os.join_path(dir, 'runner'))!
			}
			'reset' { write_native(os.join_path(dir,'runner'),'pi.runner',['server'])! }
			else { return error('Unexpected mark') }
		}
		assert loader.dirty_folders()! == step.dirty
		assert loader.dirty_folders()! == step.dirty
	}
	assert log.builds.len == 3
	loader.close_checked()!
	if _ := loader.dirty_folders() { assert false }
}
