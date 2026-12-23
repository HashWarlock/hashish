module roomplugins

import hashish.internal.model { encode, field, str_field }
import os
import rand

fn scan_sample(root string, folder string, plugin string) ! {
	dir := os.join_path(root, folder)
	os.mkdir_all(dir)!
	os.write_file(os.join_path(dir, 'web.js'), 'never loaded')!
	os.write_file(os.join_path(dir, 'plugin.json'), '{"name":"${plugin}","version":"2","title":"Sample","description":"test"}')!
}

fn test_local_ownership_rejects_nested_roots_on_component_boundaries() ! {
	root := os.join_path(os.temp_dir(), 'hs-plugin-overlap-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	scan_sample(root, 'plugins/suite', 'acme.suite')!
	scan_sample(root, 'plugins/suite/tool', 'acme.tool')!
	scan_sample(root, 'plugins-two/other', 'acme.other')!
	os.write_file(os.join_path(root, 'plan.json'), '{}')!
	for paths in [
		['plugins', 'plan.json', 'plugins'],
		['plugins', 'plan.json', 'plugins/suite'],
		['plugins/suite', 'plan.json', 'plugins'],
	] {
		if _ := local_report(root, paths, false) {
			assert false
		}
	}
	output := local_report(root, ['plugins', 'plan.json', 'plugins-two'], false)!
	assert str_field(output.as_map(), 'status') == 'inventory'
	assert field(output.as_map(), 'states').as_array().len == 46
}

fn test_broken_repository_and_bad_maker_cannot_expose_shared_implementations() {
	folders := [
		Folder{ name: '@org/suite', layer: 'own' },
		Folder{ name: '@org/suite/tool', layer: 'shared' },
		Folder{ name: '@org/suite-two/tool', layer: 'shared' },
		Folder{ name: '@org/suite', layer: 'shared' },
	]
	assert stacked(folders) == {
		1: 0
		3: 0
	}
	for code in ['not_a_file', 'outside', 'unreadable', 'not_utf8'] {
		folder := Folder{ maker_problem: code, facets: ['worker'] }
		decision := local_verdict(folder, Verdict{ kind: 'chosen', claim: 'acme.example' })
		assert decision.kind == 'refused' && decision.reason == 'maker_' + code
	}
}

fn test_watch_preserves_ownership_after_a_partial_edit_and_never_transfers_last_claim() ! {
	root := os.join_path(os.temp_dir(), 'hs-plugin-claims-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	scan_sample(root, 'plugins/a', 'acme.client')!
	mut scanner := new_scanner(root, ['plugins'])!
	first := scanner.scan()!
	assert str_field(first, 'status') == 'inventory'
	os.write_file(os.join_path(root, 'plugins', 'a', 'plugin.json'), '{')!
	scan_sample(root, 'plugins/b', 'acme.client')!
	broken := scanner.scan()!
	assert str_field(broken, 'status') == 'refused'
	rows := field(broken, 'folders').as_array()
	assert rows.len == 2
	assert str_field(rows[0].as_map(), 'reason') == 'json'
	assert str_field(rows[1].as_map(), 'reason') == 'duplicate'
	assert !encode(field(broken, 'states')).contains('acme.client')
	assert scanner.claims == {
		'own/a': 'acme.client'
	}
	os.rmdir_all(os.join_path(root, 'plugins', 'a'))!
	assert str_field(scanner.scan()!, 'status') == 'inventory'
	assert scanner.claims == {
		'own/b': 'acme.client'
	}
	// A valid new manifest supersedes the old claim immediately.
	scan_sample(root, 'plugins/b', 'acme.renamed')!
	assert str_field(scanner.scan()!, 'status') == 'inventory'
	assert scanner.claims == {
		'own/b': 'acme.renamed'
	}
}

fn test_plan_read_is_bounded_and_offline() ! {
	root := os.join_path(os.temp_dir(), 'hs-plugin-policy-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	os.mkdir_all(root)!
	for input in [' '.repeat(65535) + '{}', '['.repeat(32000) + ']'.repeat(32000),
		'{"switches":{"pi.secrets":[]}}', '{"required":["pi.search"],"required":[]}'] {
		os.write_file(os.join_path(root, 'bad.json'), input)!
		if _ := report(root, 'bad.json') {
			assert false
		}
	}
	for args in [[]string{}, [''], ['plugins', ''], ['plugins', 'a', 'b', 'c']] {
		if _ := new_scanner(root, args) {
			assert false
		}
	}
}
