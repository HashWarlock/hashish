module testing

import json2
import os
import sync
import time

struct LoaderTrace {
	revision string
	listings []ListingTrace
	calls    []BuildTrace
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
	assert trace.calls.len == 10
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
	assert count == 7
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
	println('Compared 5 pinned listings and 10 facet calls, including 7 builds.')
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
