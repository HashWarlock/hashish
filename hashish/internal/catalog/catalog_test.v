module catalog

import hashish.internal.model { field, pretty, str_field }
import hashish.internal.storage { connect_sqlite, local, replace_text, windows_component }
import json2
import os
import rand

fn fresh_catalog_path() string {
	return os.join_path(os.temp_dir(), 'hs-catalog-' + rand.uuid_v4())
}

fn sample_seed() string {
	return os.join_path(@VMODROOT, 'examples', 'dispatch.seed.json')
}

fn test_replacement_in_an_existing_directory_is_never_a_move_into_it() ! {
	root := fresh_catalog_path() + ' Café'
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'snapshot')
	replace_text(path, 'original')!
	replace_text(path, 'updated')!
	assert os.read_file(path)! == 'updated'
	replace_text(root, 'invalid') or {
		assert os.ls(root)! == ['snapshot']
		return
	}
	assert false
}

fn test_bootstrap_preserves_edits_and_creates_a_v_product() ! {
	root := fresh_catalog_path()
	defer { os.rmdir_all(root) or {} }
	init_catalog(root, {
		'name': 'Coffee Shop'
	})!
	assert !field(check(root)!.as_map(), 'ok').bool()
	diagram := local(root, 'docs/network.mmd')!
	os.write_file(diagram, 'flowchart LR\n client --> shop')!
	bootstrap(root, 'v-cli')!
	assert os.is_file(local(root, 'cmd/coffee-shop/main.v')!)
	assert !os.exists(local(root, 'package.json')!)
	assert os.read_file(diagram)!.contains('client --> shop')
	assert os.read_file(local(root, 'docs/TAD.md')!)!.contains('technology:vlang')
	assert os.read_file(local(root, '.gitignore')!)!.contains('/bin/')
	assert os.read_file(local(root, '.hashstack/.gitignore')!)! == '*\n'
	assert !field(check(root)!.as_map(), 'needsSync').bool()
	bootstrap(root, 'node-cli') or {
		assert err.msg().contains('catalog-only')
		return
	}
	assert false
}

fn test_decision_history_references_and_snapshot_replacement() ! {
	root := fresh_catalog_path()
	defer { os.rmdir_all(root) or {} }
	init_catalog(root, {
		'seed': sample_seed()
	})!
	assert field(check(root)!.as_map(), 'ok').bool()
	path := local(root, 'product.json')!
	before := os.read_file(path)!
	sync(root)!
	assert os.read_file(path)! == before
	adr := decision(root, 'ADR', 'Keep Handoffs')!
	file := str_field(adr.as_map(), 'path')
	assert file == 'docs/decisions/ADR-0001-keep-handoffs.md'
	ddr := decision(root, 'DDR', 'Display Handoffs')!
	assert str_field(ddr.as_map(), 'path') == 'docs/decisions/DDR-0002-display-handoffs.md'
	graph := open_graph(root)!
	defer { graph.close() }
	id := 'adr:0001-keep-handoffs'
	hash := str_field(graph.get(id)!.as_map(), 'hash')
	assert hash.starts_with('sha256:')
	os.write_file(local(root, file)!, '# Keep Handoffs\nOffline sorting uses [[data:Handoff]].\n')!
	assert field(check(root)!.as_map(), 'needsSync').bool()
	sync(root)!
	fresh := open_graph(root)!
	defer { fresh.close() }
	assert graph.get(hash)! !is json2.Null
	assert fresh.get(hash)! is json2.Null
	hits := fresh.search('offline sor', 'adr', 2)!.as_array()
	assert hits.len == 1
	assert str_field(hits[0].as_map(), 'id') == id
	links := fresh.neighbors(id)!.as_array()
	assert links.any(str_field(field(it.as_map(), 'node').as_map(), 'id') == 'data:Handoff')
}

fn test_pin_reviews_toolchain_changes_explicitly() ! {
	root := fresh_catalog_path()
	defer { os.rmdir_all(root) or {} }
	init_catalog(root, {
		'seed':   sample_seed()
		'stack':  'v-cli'
		'traits': 'persistent'
	})!
	path := local(root, 'mise.toml')!
	original := os.read_file(path)!
	os.write_file(path, original + '# task change\n')!
	mut rejected := false
	sync(root) or { rejected = err.msg().contains('Pin mismatch') }
	assert rejected
	os.write_file(path, '[tools]\nvlang = "0.5.4"\npython = {version="3.13.2"}\n')!
	pins := field(pin(root)!.as_map(), 'pins').as_array()
	assert pins.len == 2
	assert str_field(pins[0].as_map(), 'version') == '0.5.4'
	assert field(check(root)!.as_map(), 'ok').bool()
	catalog := os.read_file(local(root, 'product.json')!)!
	os.write_file(path, original)!
	pin(root) or {
		assert err.msg().contains('Missing tool')
		assert catalog == os.read_file(local(root, 'product.json')!)!
		return
	}
	assert false
}

fn test_snapshot_rejects_mismatched_and_stale_catalogs() ! {
	root := fresh_catalog_path()
	defer { os.rmdir_all(root) or {} }
	init_catalog(root, { 'seed': sample_seed() })!
	path := local(root, database)!
	mut db := connect_sqlite(path, storage.sqlite_read_write_create)!
	db.exec("UPDATE metadata SET digest = 'sha256:' || lower(hex(zeroblob(32)))")!
	db.close()
	if idx := open_graph(root) {
		idx.close()
		assert false, 'Accepted a snapshot with the wrong digest'
	}
	sync(root)!
	idx := open_graph(root)!
	idx.close()
	// Clearing the generation timestamp does not change the graph digest.
	mut catalog := load_catalog(root)!
	mut meta := field(catalog.product, 'meta').as_map()
	meta['lastGenerated'] = ''
	catalog.product['meta'] = meta
	replace_text(local(root, 'product.json')!, pretty(catalog.product))!
	result := check(root)!.as_map()
	assert field(result, 'needsSync').bool() && !field(result, 'ok').bool()
	assert str_field(result, 'digest') == idx.digest
	if stale := open_graph(root) {
		stale.close()
		assert false, 'Accepted a stale catalog with a matching snapshot'
	}
}

fn test_init_rollback_and_existing_files() ! {
	root := fresh_catalog_path()
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(root)!
	seed := local(root, 'bad.json')!
	ignore := local(root, '.gitignore')!
	os.write_file(ignore, 'custom')!
	os.write_file(seed, '{"documents":{"other":["docs/missing.md"]}}')!
	mut failed := false
	init_catalog(root, {
		'seed':  seed
		'stack': 'node-http'
	}) or { failed = err.msg().contains('Missing document') }
	assert failed
	for file in ['package.json', 'product.json', 'mise.toml', 'docs/TAD.md', 'src/index.mjs'] {
		assert !os.exists(local(root, file)!)
	}
	init_catalog(root, {
		'id': 'retry'
	})!
	module_path := local(root, 'v.mod')!
	os.write_file(module_path, 'existing')!
	bootstrap(root, 'v-cli') or {
		assert err.msg().contains('overwrite')
		assert !os.exists(local(root, 'mise.toml')!)
		assert os.read_file(module_path)! == 'existing'
		assert os.read_file(ignore)! == 'custom'
		assert str_field(load_catalog(root)!.product, 'stack') == 'catalog'
		return
	}
	assert false
}

fn test_paths_stay_inside_the_product() ! {
	for component in ['.. ', 'draft.', 'Con.md', 'NUL .txt', 'Lpt².json', 'COM9', 'a?b'] {
		assert !windows_component(component)
	}
	for component in ['.gitignore', 'café', 'company.json', 'lpt10.md'] {
		assert windows_component(component)
	}
	root := fresh_catalog_path()
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(root)!
	for file in ['docs//etc', '../outside', 'docs/..', 'C:/tmp', 'docs/\\share', 'docs/file\x00.md',
		'/a'] {
		local(root, file) or { continue }
		assert false, 'Accepted unsafe path: ${file}'
	}
	$if !windows {
		os.symlink(os.temp_dir(), os.join_path(root, 'docs'))!
		init_catalog(root, {
			'name': 'Test'
		}) or {
			assert err.msg().contains('Symlink')
			assert !os.exists(local(root, 'product.json')!)
			return
		}
		assert false
	}
}

fn test_invalid_seed_values_are_not_silently_replaced_by_defaults() ! {
	root := fresh_catalog_path()
	os.mkdir_all(root)!
	defer { os.rmdir_all(root) or {} }
	file := local(root, 'invalid.json')!
	for seed in ['{"meta":{"id":123}}', '{"identity":{"name":true}}',
		'{"identity":{"alias":"unexpected"}}'] {
		os.write_file(file, seed)!
		init_catalog(root, {
			'seed': file
		}) or {
			assert !os.exists(local(root, 'product.json')!)
			continue
		}
		assert false, 'Invalid seed created a catalog'
	}
}
