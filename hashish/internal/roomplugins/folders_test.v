module roomplugins

import json2
import os
import rand

fn folder_fixture() !string {
	root := os.join_path(os.temp_dir(), 'hashish-folders-' + rand.uuid_v4())
	os.mkdir_all(os.join_path(root, 'plugins'))!
	return root
}

fn folder_refused(root string, path string, layer string) {
	read_folders(root, path, layer) or {
		assert err.msg() in [folder_input_error, folder_facet_error, folder_limit_error,
			folder_listing_error]
		return
	}
	assert false, 'Unsafe or ambiguous plugin discovery succeeded'
}

fn test_folder_metadata_has_the_same_case_rules_on_every_volume() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	dir := os.join_path(root, 'plugins', 'example')
	os.mkdir(dir)!
	os.write_file(os.join_path(dir, 'web.ts'), '')!
	os.write_file(os.join_path(dir, 'readme.md'), 'text')!
	rows := read_folders(root, 'plugins', 'own')!
	assert rows.len == 1 && !rows[0].readme
	for name in ['PACKAGE.JSON', 'Plugin.json', 'Plugin.ts'] {
		path := os.join_path(dir, name)
		os.write_file(path, '{}')!
		folder_refused(root, 'plugins', 'own')
		os.rm(path)!
	}
}

struct FolderFixtureName {
	name string
}

struct FolderFixtureText {
	text     string
	shipped  bool
	expected FolderFixtureName
}

struct FolderFixtures {
	revision  string
	manifests []FolderFixtureText
	makers    []FolderFixtureText
}

// Build the layout with all 44 pinned manifests and 43 maker declarations.
// No upstream checkout, runtime or plugin execution is needed.
fn test_discover_pinned_roam_folders_as_local_data() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	catalog := bundled()!
	fixture := json2.decode[FolderFixtures]($embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-discovery.json').to_string())!
	assert fixture.revision == catalog.revision
	mut manifests := map[string]string{}
	mut makers := map[string]string{}
	for item in fixture.manifests {
		if item.shipped { manifests[item.expected.name] = item.text }
	}
	for item in fixture.makers {
		if bundled_name(item.expected.name) { makers[item.expected.name] = item.text }
	}
	assert makers.len == 43
	os.write_file(os.join_path(root, 'plugins', 'package.json'), '{"chord":{"plugins":["*"]}}')!
	for p in catalog.plugins {
		dir := os.join_path(root, 'plugins', p.name[3..])
		os.mkdir(dir)!
		os.write_file(os.join_path(dir, 'plugin.json'), manifests[p.name]!)!
		if p.name in makers {
			os.write_file(os.join_path(dir, 'plugin.ts'), makers[p.name])!
		}
		for kind in p.facets {
			ext := if kind == 'web' { '.tsx' } else { '.ts' }
			os.write_file(os.join_path(dir, kind + ext), 'inert facet')!
		}
	}
	folders := read_folders(root, 'plugins', 'own')!
	assert folders.len == 44
	for i, row in folders {
		p := catalog.plugins[i]
		assert row.name == p.name[3..] && row.layer == 'own' && row.layout == 'folder'
		assert row.facets == p.facets
		assert row.manifest == manifests[p.name] && row.manifest_problem == ''
		assert row.maker == makers[p.name]
		assert row.maker_problem == if p.name == 'pi.translations' { 'missing' } else { '' }
		assert row.last_claim == ''
	}
}

fn test_discover_scoped_src_and_single_file_plugins_deterministically() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	plugins := os.join_path(root, 'plugins')
	for dir in ['node_modules', '.hidden', 'zeta', 'alpha', '@studio'] {
		os.mkdir(os.join_path(plugins, dir))!
	}
	scoped := os.join_path(plugins, '@studio', 'tools')
	os.mkdir_all(os.join_path(scoped, 'src'))!
	os.write_file(os.join_path(scoped, 'plugin.json'), '\ufeff{"name":"studio.tools"}')!
	os.write_file(os.join_path(scoped, 'plugin.ts'), 'wrong')!
	os.write_file(os.join_path(scoped, 'src', 'plugin.ts'), 'right')!
	os.write_file(os.join_path(scoped, 'src', 'worker.mjs'), 'inert')!
	os.write_file(os.join_path(scoped, 'src', 'web.jsx'), 'ignored')!
	os.write_file(os.join_path(scoped, 'README.md'), 'Read me')!
	os.write_file(os.join_path(scoped, 'CHANGELOG.md'), 'Changes')!
	alpha := os.join_path(plugins, 'alpha')
	os.mkdir(os.join_path(alpha, 'src'))!
	os.write_file(os.join_path(alpha, 'src', 'server.ts'), 'ignored')!
	os.write_file(os.join_path(alpha, 'src', 'plugin.ts'), 'ignored')!
	os.write_file(os.join_path(alpha, 'web.tsx'), 'inert')!
	os.write_file(os.join_path(plugins, 'package.json'), '{"private":true}')!
	for file in ['home.panel.web.ts', 'home.panel.worker.mjs', 'home.panel.server.js', 'other.test.ts',
		'file.ts'] {
		os.write_file(os.join_path(plugins, file), 'inert')!
	}
	rows := read_folders(root, 'plugins', 'shared')!
	assert rows.map(it.name) == ['@studio/tools', 'alpha', 'home.panel', 'zeta']
	assert rows.all(it.layer == 'shared' && it.last_claim == '')
	assert rows[0].facets == ['worker'] && rows[0].maker == 'right'
	assert rows[0].manifest == '{"name":"studio.tools"}'
	assert rows[0].readme && rows[0].changelog
	assert rows[1].facets == ['web'] && rows[1].maker_problem == 'missing'
	assert rows[2].layout == 'file' && rows[2].facets == ['server', 'worker', 'web']
	assert rows[2].manifest_problem == 'missing' && rows[2].maker_problem == 'missing'
	assert rows[3].facets.len == 0 && rows[3].manifest_problem == 'missing'
	assert read_folders(root, 'plugins', 'shared')! == rows
	assert os.read_file(os.join_path(scoped, 'plugin.ts'))! == 'wrong'
}

fn test_discovery_never_returns_unreadable_text_or_truncated_prefixes() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	dir := os.join_path(root, 'plugins', 'example')
	os.mkdir(dir)!
	manifest := os.join_path(dir, 'plugin.json')
	maker := os.join_path(dir, 'plugin.ts')
	os.write_file(os.join_path(dir, 'server.ts'), 'inert')!
	os.write_file(manifest, 'a'.repeat(plugin_file_bytes))!
	os.write_file(maker, '')!
	exact := read_folders(root, 'plugins', 'own')![0]
	assert exact.manifest.len == plugin_file_bytes && exact.manifest_problem == ''
	assert exact.maker == '' && exact.maker_problem == ''
	os.write_file(manifest, 'a'.repeat(plugin_file_bytes + 1))!
	os.write_file_array(maker, [u8(0xc3), 0x28])!
	bad := read_folders(root, 'plugins', 'own')![0]
	assert bad.manifest == '' && bad.manifest_problem == 'too_large'
	assert bad.maker == '' && bad.maker_problem == 'not_utf8'
	os.rm(maker)!
	os.rm(manifest)!
	os.mkdir(maker)!
	os.write_file(manifest, 'sensitive')!
	os.link(manifest, os.join_path(dir, 'README.md'))!
	unsafe_files := read_folders(root, 'plugins', 'own')![0]
	assert unsafe_files.maker == '' && unsafe_files.maker_problem == 'not_a_file'
	assert unsafe_files.manifest == '' && unsafe_files.manifest_problem == 'not_a_file'
	assert !unsafe_files.readme
}

fn test_discovery_rejects_ambiguous_and_unsafe_facets() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	plugins := os.join_path(root, 'plugins')
	dir := os.join_path(plugins, 'profile')
	os.mkdir(dir)!
	os.write_file(os.join_path(dir, 'web.tsx'), 'inert')!
	collision := os.join_path(plugins, 'profile.web.ts')
	os.write_file(collision, 'inert')!
	folder_refused(root, 'plugins', 'own')
	os.rm(collision)!
	duplicate := os.join_path(dir, 'web.js')
	os.write_file(duplicate, 'inert')!
	folder_refused(root, 'plugins', 'own')
	os.rm(duplicate)!
	os.mkdir(os.join_path(dir, 'server.ts'))!
	folder_refused(root, 'plugins', 'own')
	os.rmdir(os.join_path(dir, 'server.ts'))!
	single := os.join_path(plugins, 'other.server.ts')
	os.write_file(single, 'inert')!
	alias := os.join_path(plugins, 'other.server.mjs')
	os.write_file(alias, 'inert')!
	folder_refused(root, 'plugins', 'own')
	os.rm(alias)!
	os.link(single, os.join_path(root, 'elsewhere'))!
	folder_refused(root, 'plugins', 'own')
}

fn test_discovery_rejects_links_at_each_boundary() ! {
	$if !windows {
		root := folder_fixture()!
		defer { os.rmdir_all(root) or {} }
		plugins := os.join_path(root, 'plugins')
		target := os.join_path(root, 'private')
		os.write_file(target, 'sensitive')!
		os.symlink(plugins, os.join_path(root, 'alias'))!
		folder_refused(root, 'alias', 'own')
		dir := os.join_path(plugins, 'linked')
		os.symlink(os.join_path(root, 'missing'), dir)!
		folder_refused(root, 'plugins', 'own')
		os.rm(dir)!
		os.mkdir(dir)!
		os.symlink(target, os.join_path(dir, 'plugin.json'))!
		os.symlink(target, os.join_path(dir, 'plugin.ts'))!
		os.symlink(target, os.join_path(dir, 'README.md'))!
		row := read_folders(root, 'plugins', 'own')![0]
		assert row.manifest_problem == 'outside' && row.manifest == ''
		assert row.maker_problem == 'outside' && row.maker == '' && !row.readme
		src := os.join_path(dir, 'src')
		os.symlink(plugins, src)!
		folder_refused(root, 'plugins', 'own')
		os.rm(src)!
		os.symlink(target, os.join_path(dir, 'server.js'))!
		folder_refused(root, 'plugins', 'own')
		os.rm(os.join_path(dir, 'server.js'))!
		os.symlink(target, os.join_path(plugins, 'notes.web.tsx'))!
		folder_refused(root, 'plugins', 'own')
	}
}

fn test_discovery_refuses_unsafe_roots_layers_and_candidate_overflow() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	plugins := os.join_path(root, 'plugins')
	assert read_folders(root, 'plugins', 'shared')!.len == 0
	for path in ['', '.', '../sensitive', 'plugins/', 'plugins/../plugins', 'plugins\\path',
		'plugins:NUL', 'sensitive', '/absolute', 'plugins\x00secret', 'x/'.repeat(61) + 'y'] {
		folder_refused(root, path, 'own')
	}
	folder_refused('', 'plugins', 'own')
	folder_refused(root, 'plugins', 'shipped')
	os.write_file(os.join_path(root, 'regular'), 'sensitive')!
	folder_refused(root, 'regular', 'shared')
	for i in 0 .. 128 {
		os.write_file(os.join_path(plugins, 'p' + i.str() + '.server.ts'), 'inert')!
	}
	assert read_folders(root, 'plugins', 'own')!.len == 128
	os.mkdir(os.join_path(plugins, 'one-more'))!
	folder_refused(root, 'plugins', 'own')
}

fn listing_member(repo string, name string) ! {
	dir := os.join_path(repo, name)
	os.mkdir_all(dir)!
	os.write_file(os.join_path(dir, 'server.ts'), 'inert')!
}

fn listing_package(repo string, patterns string) ! {
	os.write_file(os.join_path(repo, 'package.json'), '{"private":true,"chord":{"plugins":[' +
		patterns + ']},"scripts":{"prepare":"inert: \\"never run\\""}}')!
}

// Chord discover.test.ts: one repository at the root, and a repository
// inside a root. Positives form a set regardless of exclusion order.
fn test_package_listing_resolves_paths_globs_scopes_and_exclusions() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	plugins := os.join_path(root, 'plugins')
	suite := os.join_path(plugins, '@studio', 'suite')
	for path in ['notes', 'extra/search', 'extra/old', 'deep/a/b/p1', 'unlisted'] {
		listing_member(suite, path)!
	}
	os.write_file(os.join_path(suite, 'server.ts'), 'inert')!
	listing_package(suite, '"!extra/old","./notes/","extra/*","deep/**/p?","notes"')!
	listing_member(plugins, 'standalone')!
	listing_package(os.join_path(plugins, 'standalone'), '"."')!
	os.write_file(os.join_path(plugins, 'loose.web.tsx'), 'inert')!
	rows := read_folders(root, 'plugins', 'own')!
	assert rows.map(it.name) == ['@studio/suite/deep/a/b/p1', '@studio/suite/extra/search',
		'@studio/suite/notes', 'loose', 'standalone']
	assert rows[3].layout == 'file'
	listing_package(plugins, '"@studio/suite/notes", "standalone", "!nonexistent"')!
	listed := read_folders(root, 'plugins', 'own')!
	assert listed.map(it.name) == ['@studio/suite/notes', 'standalone']
	assert listed.all(it.layout == 'folder' && it.facets == ['server'])
}

fn test_package_glob_pruning_and_depth_bound() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	plugins := os.join_path(root, 'plugins')
	for path in ['public', 'a/b/c/d/e/p0', 'a/b/c/d/e/f/p1', '..generated', '.cache/p2',
		'node_modules/p3', 'docs/p4'] {
		listing_member(plugins, path)!
	}
	listing_package(plugins, '"**/p?","!docs/*","..generated"')!
	assert read_folders(root, 'plugins', 'shared')!.map(it.name) == ['..generated', 'a/b/c/d/e/p0']
	// A direct path can name a folder beyond glob depth six.
	listing_package(plugins, '"a/b/c/d/e/f/p1"')!
	assert read_folders(root, 'plugins', 'own')![0].name == 'a/b/c/d/e/f/p1'
	$if !windows {
		// A pruned branch must never visit its unsafe descendants.
		os.symlink(plugins, os.join_path(plugins, 'docs', 'loop'))!
		listing_package(plugins, '"pub*","a/b/*/d/e/p?"')!
		assert read_folders(root, 'plugins', 'own')!.map(it.name) == ['a/b/c/d/e/p0', 'public']
		listing_package(plugins, '"docs/*"')!
		folder_refused(root, 'plugins', 'own')
	}
}

fn test_package_listing_never_falls_back_or_leaks_input() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	plugins := os.join_path(root, 'plugins')
	listing_member(plugins, 'visible')!
	listing_member(plugins, 'visible/inner')!
	listing_member(plugins, 'source/src')!
	os.write_file(os.join_path(plugins, 'flat.server.ts'), 'inert')!
	file := os.join_path(plugins, 'package.json')
	for bad in ['{', '[]', '{"chord":false}', '{"chord":{"plugins":null}}',
		'{"chord":{"plugins":"private-text"}}', '{"chord":{"plugins":[1]}}',
		'{"chord":{"plugins":["private-text"]},"chord":{}}',
		r'{"chord":{"plugins":["private-text"],"pl\u0075gins":["visible"]}}',
		' '.repeat(plugin_file_bytes) + '{}', '{"foo":' + '['.repeat(64) + ']'.repeat(64) + '}'] {
		os.write_file(file, bad)!
		folder_refused(root, 'plugins', 'own')
	}
	for bad in ['', '""', '"."', '"private-text"', '"!visible"', '"none/*"', '"source"',
		'"visible","visible/inner"', '"visible","Visible"', '"visible","!visible"',
		'"visible","../private-text"', '"./../visible"', '"a/../visible"', '"/visible"', '"C:/folder"',
		'"//network/share"', r'"a\\visible"', '"flat.server.ts"',
		'"' + 'x'.repeat(257) + '","visible"', '"visible",'.repeat(64) + '"visible"'] {
		listing_package(plugins, bad)!
		folder_refused(root, 'plugins', 'own')
	}
	os.write_file_array(file, [u8(0xff)])!
	folder_refused(root, 'plugins', 'own')
	listing_package(plugins, '"visible"')!
	os.link(file, os.join_path(root, 'alias'))!
	folder_refused(root, 'plugins', 'own')
	os.rm(file)!
	os.write_file(os.join_path(plugins, 'visible', 'package.json'), '{')!
	folder_refused(root, 'plugins', 'own')
}

fn test_package_listing_budgets_apply_before_deduplication() ! {
	glob := compile_glob('a*')!
	mut work := ListingBudget{ match_work: 8 }
	assert work.check(glob, 'abcd')!
	if _ := work.check(glob, 'abcd') {
		assert false
	}
	mut checks := ListingBudget{ checks: 1 }
	assert checks.check(glob, 'abcd')!
	if _ := checks.check(glob, 'abcd') {
		assert false
	}
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	plugins := os.join_path(root, 'plugins')
	for i in 0 .. 17 { listing_member(plugins, 'plugin' + i.str())! }
	listing_package(plugins, '"*",'.repeat(63) + '"*"')!
	folder_refused(root, 'plugins', 'own')
	listing_package(plugins, '"{a,b,c,d,e}*",'.repeat(63) + '"*"')!
	folder_refused(root, 'plugins', 'own')
	listing_package(plugins, '"plugin*",'.repeat(59) + '"plugin*"')!
	assert read_folders(root, 'plugins', 'own')!.len == 17
	os.rm(os.join_path(plugins, 'package.json'))!
	for i in 0 .. 3 {
		listing_package(os.join_path(plugins, 'plugin' + i.str()), '".",'.repeat(63) + '"."')!
	}
	folder_refused(root, 'plugins', 'own')
}

fn test_ancestor_workspace_inputs_share_the_repository_file_guards() ! {
	root := folder_fixture()!
	defer { os.rmdir_all(root) or {} }
	plugins := os.join_path(root, 'plugins')
	listing_member(plugins, 'teams/tools/review')!
	listing_package(plugins, '"teams/tools/review"')!
	os.write_file(os.join_path(plugins, 'teams', 'tools', 'review', 'package.json'), '{}')!
	parent := os.join_path(plugins, 'teams', 'package.json')
	for bad in ['{"workspaces":["tools/*"],"work\\u0073paces":[]}', '{"workspaces":',
		'{"workspaces":["../tools/*"]}', '{"workspaces":[' + 'null,'.repeat(64) + '"tools/*"]}',
		' '.repeat(plugin_file_bytes) + '{}'] {
		os.write_file(parent, bad)!
		folder_refused(root, 'plugins', 'own')
	}
	os.rm(parent)!
	outside := os.join_path(root, 'outside.json')
	os.write_file(outside, '{"workspaces":["tools/*"]}')!
	os.link(outside, parent)!
	folder_refused(root, 'plugins', 'own')
	os.rm(parent)!
	$if !windows {
		os.symlink(outside, parent)!
		folder_refused(root, 'plugins', 'own')
		os.rm(parent)!
	}
	os.write_file(parent, '{"workspaces":{"packages":[false,"tools/*"]}}')!
	rows := read_folders(root, 'plugins', 'own')!
	assert rows.len == 1
	assert rows[0].provenance.top == 'teams'
	assert rows[0].provenance.dir == 'teams/tools/review'
}
