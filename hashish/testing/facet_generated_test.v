module testing

import hashish.internal.model
import json2
import os
import time

struct RecipeTrace {
	revision string
	sources  []RecipeSource
	changes  []RecipeChange
}

struct RecipeSource {
	file      string
	body      string
	hash      string
	rewritten bool
}

struct RecipeChange {
	action  string
	file    string
	changed []string
}

fn recipe_checkout() !Tree {
	t := make_tree()!
	dir := os.join_path(t.dirs.root, 'apps', 'review')
	put_source(os.join_path(dir, 'plugin.json'), '{"name":"ext.review","title":"Review","description":"Synthetic release review.","version":"1"}')!
	for name in ['worker.v', 'server.v'] {
		put_source(os.join_path(dir, name), 'module main\n')!
	}
	return t
}

fn recipe_worker(_ Runtime) !WorkerFacet {
	return WorkerFacet{ close: fn () ! {} }
}

fn fixture_recipe_copy(source string, _ map[string]string) !string {
	return source
}

fn test_recorded_source_survives_transformation_and_matches_chord() ! {
	tree := recipe_checkout()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	trace := json2.decode[RecipeTrace]($embed_file('@VMODROOT/hashish/testing/testdata/pi-facet-generated.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.sources.len == 3 && trace.changes.len == 9
	mut raw := map[string]string{}
	for sample in trace.sources {
		assert model.sha(sample.body) == 'sha256:' + sample.hash
		assert sample.rewritten == (sample.body.contains('import.meta') || sample.body.contains('__filename'))
		raw[sample.file] = sample.body
		put_source(os.join_path(root, sample.file), sample.body)!
	}
	render := fn (entry string, inputs map[string]string) !string {
		assert inputs.keys().sorted() == ['schema/label.ts', 'schema/rules.ts']
		assert inputs['schema/rules.ts']!.trim_space() == 'export const where = import.meta.url;'
		assert inputs['schema/label.ts']!.trim_space() == 'export const label = "Review";'
		return entry + 'import modules.labels\nfn main() { labels.review() }\n'
	}
	put_source(os.join_path(root, 'modules', 'labels', 'labels.v'), 'module labels\npub fn review() {}\n')!
	mut names := ['schema/rules.ts', 'schema/label.ts']
	accepted := FacetGenerator{ folder: 'review', kind: 'worker', sources: names, generate: render }
	rejected := FacetGenerator{ folder: 'review', kind: 'server', sources: ['schema/declined.ts'], generate: fixture_recipe_copy }
	opts := FacetOptions{ import_roots: ['modules'], generators: [accepted, rejected] }
	scan := scan_checkout(root, 'apps', .plugins, opts)!
	assert scan.dependencies.map(it.path) == ['modules/labels']
	worker := scan.facets.filter(it.kind == 'worker').first()
	server := scan.facets.filter(it.kind == 'server').first()
	files := scan.build_inputs(root, worker)!
	assert files['apps/review/worker.v']!.contains('labels.review()')
	assert 'modules/labels/labels.v' in files
	assert !files.keys().any(it.starts_with('schema/'))
	assert 'modules/labels/labels.v' !in scan.build_inputs(root, server)!
	mut reverse := names.clone()
	reverse.reverse_in_place()
	assert scan_checkout(root, 'apps', .plugins, FacetOptions{
		...opts
		generators: [
			rejected,
			FacetGenerator{ ...accepted, sources: reverse },
		]
	})!.facets == scan.facets
	loader := facet_loader(root, 'apps', .plugins, [
		LinkedFacet{
			input: FacetInput(worker)
			build: fn () !Plugin {
				return Plugin{ name: 'ext.review', worker: recipe_worker }
			}
		},
		LinkedFacet{ input: FacetInput(server), build: fn () !Plugin { return error('declined') } },
	], opts)!
	defer { loader.close() }
	names[0] = 'schema/declined.ts'
	loader.plugin_facet('review', 'worker')!
	if _ := loader.plugin_facet('review', 'server') {
		assert false
	}
	for step in trace.changes {
		file := os.join_path(root, step.file)
		match step.action {
			'check' {}
			'edit' { os.write_file(file, raw[step.file]! + ' ')! }
			'delete' { os.rm(file)! }
			'restore' { os.write_file(file, raw[step.file]!)! }
			else {
				assert false
			}
		}
		assert loader.changed_inputs()! == step.changed
		if step.changed.len == 0 {
			loader.plugin_facet('review', 'worker')!
			assert scan.build_inputs(root, worker)! == files
		} else {
			if _ := loader.plugin_facet('review', 'worker') {
				assert false
			}
			if _ := scan.build_inputs(root, worker) {
				assert false
			}
		}
	}
	// The physical entry is intact after both successful and failed builds.
	assert os.read_file(os.join_path(root, 'apps', 'review', 'worker.v'))! == 'module main\n'
	mut samples := []i64{}
	for _ in 0 .. 30 {
		sw := time.new_stopwatch()
		loader.plugin_facet('review', 'worker')!
		samples << sw.elapsed().nanoseconds()
	}
	println(json2.encode({
		'generated_revalidation_ns': samples
	}))
	os.write_file(os.join_path(root, 'modules', 'labels', 'labels.v'), 'module labels\n')!
	assert loader.dirty_folders()! == ['review']
	assert loader.changed_inputs()! == ['modules/labels/labels.v']
	if _ := loader.plugin_facet('review', 'worker') {
		assert false
	}
	loader.close_checked() or {
		assert err.msg() == 'Plugin inputs changed: modules/labels/labels.v'
		return
	}
	assert false
}

@[heap]
struct RecipeState {
mut:
	extra  string
	fail   bool
	writes int
	edit   string
}

fn (mut state RecipeState) plan() FacetGenerator {
	return FacetGenerator{
		folder:   'review'
		kind:     'server'
		sources:  ['schema/review.txt']
		generate: fn [mut state] (template string, inputs map[string]string) !string {
			if state.fail { return error('private generator details') }
			return template + '// ' + inputs['schema/review.txt']! + state.extra
		}
	}
}

fn (mut state RecipeState) loader(root string) !FacetLoader {
	opts := FacetOptions{ generators: [state.plan()] }
	input := facet_inputs(root, 'apps', .plugins, opts)!.filter(it.kind == 'server').first()
	link := LinkedFacet{
		input: input
		build: fn [mut state] () !Plugin {
			state.writes++
			if state.edit != '' { os.write_file(state.edit, 'changed')! }
			return Plugin{ name: 'ext.review' }
		}
	}
	return facet_loader(root, 'apps', .plugins, [link], opts)!
}

fn test_render_failure_and_content_drift_are_scoped_and_recoverable() ! {
	tree := recipe_checkout()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	path := os.join_path(root, 'schema', 'review.txt')
	put_source(path, 'ready')!
	mut state := &RecipeState{ edit: path }
	loader := state.loader(root)!
	defer { loader.close() }
	if _ := loader.plugin_facet('review', 'server') {
		assert false
	}
	assert state.writes == 1 && loader.changed_inputs()!.len == 0
	os.write_file(path, 'ready')!
	state.edit = ''
	loader.plugin_facet('review', 'server')!
	assert state.writes == 2
	state.extra = 'draft'
	assert loader.dirty_folders()! == ['review']
	assert loader.changed_inputs()! == ['apps/review/server.v']
	if _ := loader.plugin_facet('review', 'server') {
		assert false
	}
	state.extra = ''
	state.fail = true
	if _ := loader.plugin_facet('review', 'server') {
		assert false
	} else {
		assert err.msg() == unavailable
	}
	assert loader.changed_inputs()! == ['apps/review/server.v']
	state.fail = false
	loader.plugin_facet('review', 'server')!
	assert state.writes == 2 && loader.changed_inputs()!.len == 0
	loader.run_checked(fn [path] (l FacetLoader) ! {
		l.close()
		os.write_file(path, 'edited')!
	}) or {
		assert err.msg() == 'The checkout changed during this process. Review schema/review.txt'
		return
	}
	assert false
}

fn bad_recipe(root string, recipes []FacetGenerator) {
	if _ := facet_inputs(root, 'apps', .plugins, generators: recipes) {
		assert false
	} else {
		assert err.msg() == unavailable
	}
}

fn test_generator_scope_limits_and_missing_inputs() ! {
	tree := recipe_checkout()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	put_source(os.join_path(root, 'schema', 'review.txt'), 'ok')!
	base := FacetGenerator{ folder: 'review', kind: 'server', generate: fixture_recipe_copy }
	bad_recipe(root, [base, base])
	bad_recipe(root, [FacetGenerator{ ...base, kind: 'web' }])
	bad_recipe(root, [FacetGenerator{ ...base, kind: '../worker' }])
	bad_recipe(root, [FacetGenerator{ ...base, folder: 'missing' }])
	for sources in [['../review.txt'], ['schema/../review.txt'], ['schema\\review.txt'],
		['schema/missing'], ['.git/config'], ['node_modules/one'], ['sdk/worker/worker.v'],
		['apps/review/worker.v'], ['schema/review.txt', 'schema/review.txt'],
		['schema/review.txt', 'schema/REVIEW.txt'], []string{len: 65, init: 'schema/review.txt'}] {
		bad_recipe(root, [FacetGenerator{ ...base, sources: sources }])
	}
	for invalid in ['', 'x'.repeat(65537), 'x\x00', [u8(255)].bytestr()] {
		bad_recipe(root, [FacetGenerator{
			...base
			generate: fn [invalid] (_ string, _ map[string]string) !string {
				return invalid
			}
		}])
	}
	normal := facet_inputs(root, 'apps', .plugins)!
	generated := facet_inputs(root, 'apps', .plugins, generators: [base])!
	assert generated.filter(it.kind == 'server') != normal.filter(it.kind == 'server')
	assert generated.filter(it.kind == 'worker') == normal.filter(it.kind == 'worker')
	$if !windows {
		os.symlink(os.join_path(root, 'schema', 'review.txt'), os.join_path(root, 'schema', 'other.txt'))!
		bad_recipe(root, [FacetGenerator{ ...base, sources: ['schema/other.txt'] }])
	}
}

fn test_edits_inside_generation_and_reauthorization_block_reuse() ! {
	tree := recipe_checkout()!
	defer { tree.remove() or {} }
	root := tree.dirs.root
	file := os.join_path(root, 'schema', 'review.txt')
	put_source(file, 'before')!
	mut state := &RecipeState{}
	base := state.plan()
	bad_recipe(root, [FacetGenerator{
		...base
		generate: fn [file] (source string, _ map[string]string) !string {
			os.write_file(file, 'after')!
			return source
		}
	}])
	os.write_file(file, 'before')!
	options := FacetOptions{ generators: [base] }
	input := facet_inputs(root, 'apps', .plugins, options)!.filter(it.kind == 'server').first()
	check := fn [file, mut state] () bool {
		state.writes++
		if state.writes == 2 { os.write_file(file, 'after') or { return false } }
		return true
	}
	link := LinkedFacet{
		input: input
		build: fn [check] () !Plugin {
			return Plugin{ name: 'ext.review', approved: check }
		}
	}
	loader := facet_loader(root, 'apps', .plugins, [link], options)!
	defer { loader.close() }
	loader.plugin_facet('review', 'server')!
	if _ := loader.plugin_facet('review', 'server') {
		assert false
	}
	assert state.writes == 2
	assert loader.changed_inputs()! == ['schema/review.txt']
	os.write_file(file, 'before')!
	loader.plugin_facet('review', 'server')!
	loader.close_checked()!
}
