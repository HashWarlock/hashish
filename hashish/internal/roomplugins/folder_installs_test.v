module roomplugins

import json2
import os
import rand
import time

fn install_temp() string {
	return os.join_path(os.temp_dir(), 'vroom-install-' + rand.uuid_v4())
}

fn install_write(root string, path string, text string) ! {
	file := os.join_path(root, 'plugins', path)
	os.mkdir_all(os.dir(file))!
	os.write_file(file, text)!
}

fn install_sample(root string, path string, name string, worker bool) ! {
	install_write(root, path + '/plugin.json',
		'{"name":"${name}","title":"Demo","version":"1","description":"test"}')!
	facet := if worker { 'worker.ts' } else { 'server.ts' }
	install_write(root, path + '/' + facet, 'throw new Error("must never execute")')!
}

fn install_manifest(root string, path string, version string, external bool) ! {
	extra := if external { ',"chord":{"external":["lib"]}' } else { '' }
	install_write(root, path + '/package.json', '{"dependencies":{"lib":"${version}"}${extra}}')!
}

fn install_lib(root string, version string, locked bool) ! {
	install_write(root, 'repo/node_modules/lib/package.json', '{"name":"lib","version":"${version}"}')!
	if locked {
		install_write(root, 'repo/package-lock.json',
			'{"lockfileVersion":3,"packages":{"":{"dependencies":{"lib":"${version}"}},"node_modules/lib":{"version":"${version}"}}}')!
	}
}

fn install_scope(names []string) InstallScope {
	return InstallScope{
		principal: 'sha256:' + 'a'.repeat(64)
		product:   'inventory'
		room:      '00000000-0000-0000-0000-000000000001'
		layer:     'plugins'
		plugins:   names
	}
}

fn install_grant(q InstallScope) InstallGrant {
	return InstallGrant{true, true, q == install_scope(q.plugins) || (q.required == ['acme.required']
		&& q.product == 'inventory'), 1, time.now().unix_milli() + 60000}
}

fn install_prepare(b InstallBuild) !string {
	if 'lib' in b.missing { return error('do not reveal a private registry URL') }
	v := b.versions['lib'] or { return 'plain' }
	return 'lib-' + v.replace('.', '-')
}

// The eleven behaviors of the pinned plugin-sources/accepted-installs.test.ts.
// Native callbacks prepare V bindings from versions and never evaluate JS.
fn test_author_install_needs_a_matching_lock_and_never_waits_for_a_watcher() ! {
	for locked in [true, false] {
		root := install_temp()
		defer { os.rmdir_all(root) or {} }
		install_sample(root, 'repo', 'ana.deps', false)!
		install_manifest(root, 'repo', '1.0.0', false)!
		install_lib(root, '1.0.0', locked)!
		f, first := stage_folder_installs(root, install_scope(['ana.deps']), install_grant, install_prepare)!
		assert first.states == [InstallStatus{'ana.deps', true, 'ready', '', 'lib-1-0-0'}]
		install_manifest(root, 'repo', '1.3.0', false)!
		if locked {
			assert f.inspect()!.states[0].next == 'apply'
			pending := f.apply()!
			assert pending.rebuilt.len == 0
			assert pending.states == [InstallStatus{'ana.deps', true, 'deps_changed', 'apply', 'lib-1-0-0'}]
		}
		install_lib(root, '1.3.0', locked)!
		result := f.apply()!
		assert result.states == [InstallStatus{'ana.deps', true, 'ready', '', 'lib-1-3-0'}]
		assert result.rebuilt == ['ana.deps']
		assert f.apply()!.rebuilt.len == 0
		f.close()!
		if _ := f.inspect() {
			assert false
		}
	}
}

fn install_pair(root string) !InstallScope {
	for part in ['one', 'two'] { install_sample(root, 'repo/' + part, 'ana.' + part, false)! }
	install_write(root, 'repo/package.json', '{"chord":{"plugins":["one","two"]}}')!
	return install_scope(['ana.one', 'ana.two'])
}

fn test_switch_and_recheck_cannot_accept_a_shared_install() ! {
	for toggle in [true, false] {
		root := install_temp()
		defer { os.rmdir_all(root) or {} }
		scope := install_pair(root)!
		f, first := stage_folder_installs(root, scope, install_grant, install_prepare)!
		assert first.rebuilt == scope.plugins
		install_write(root, 'repo/package.json', '{"chord":{"plugins":["one","two"]},"dependencies":{"lib":"1.3.0"}}')!
		install_lib(root, '1.3.0', false)!
		r := if toggle { f.set_enabled('ana.one', false)! } else { f.recheck('ana.one')! }
		assert r.rebuilt.len == 0 && r.states.len == 2
		assert r.states[0].enabled == !toggle
		assert r.states[1] == InstallStatus{'ana.two', true, 'deps_changed', 'apply', 'plain'}
		assert f.inspect()!.states.all(it.next == 'apply')
		assert f.apply()!.rebuilt == scope.plugins
		f.close()!
	}
}

fn test_targeted_recheck_does_not_commit_unrelated_requiredness() ! {
	root := install_temp()
	defer { os.rmdir_all(root) or {} }
	for part in ['one', 'required', 'other'] { install_sample(root, part, 'acme.' + part, false)! }
	install_write(root, 'one/package.json', '{}')!
	scope := InstallScope{ ...install_scope(['acme.one', 'acme.required', 'acme.other']), required: ['acme.required'] }
	f, _ := stage_folder_installs(root, scope, install_grant, install_prepare)!
	install_write(root, 'one/package.json', '{"version":"2.0.0"}')!
	before := f.inspect()!
	assert before.states.filter(it.next == 'apply').map(it.plugin) == ['acme.one']
	install_write(root, 'required/plugin.json', '{"name":"acme.required","title":"Demo","description":"test","version":"1","requires":["acme.other"]}')!
	if _ := f.recheck('acme.one') {
		assert false
	} else {
		assert err.msg().contains('Apply')
	}
	install_sample(root, 'required', 'acme.required', false)!
	assert f.inspect()! == before
	assert !f.set_enabled('acme.other', false)!.states.filter(it.plugin == 'acme.other')[0].enabled
	if _ := f.set_enabled('acme.required', false) {
		assert false
	}
	f.close()!
}

fn test_only_a_current_external_at_a_different_version_needs_restart() ! {
	for i, from in [true, false, true, true] {
		root := install_temp()
		defer { os.rmdir_all(root) or {} }
		install_sample(root, 'repo', 'ana.lib', false)!
		install_manifest(root, 'repo', '1.0.0', from)!
		install_lib(root, '1.0.0', false)!
		scope := install_scope(['ana.lib'])
		f, _ := stage_folder_installs(root, scope, install_grant, install_prepare)!
		install_manifest(root, 'repo', '2.0.0', i != 0)!
		install_lib(root, if i == 3 { '1.0.0' } else { '2.0.0' }, false)!
		assert f.inspect()!.states[0].next == 'apply'
		r := f.apply()!
		if i == 2 {
			assert r.states == [InstallStatus{'ana.lib', true, 'deps_changed', 'restart', 'lib-1-0-0'}]
			assert f.apply()! == r
			f.close()!
			fresh, after := stage_folder_installs(root, scope, install_grant, install_prepare)!
			assert after.states == [InstallStatus{'ana.lib', true, 'ready', '', 'lib-2-0-0'}]
			fresh.close()!
		} else {
			assert r.states[0].kind == 'ready' && r.rebuilt == ['ana.lib']
			f.close()!
		}
	}
}

fn test_disabled_workspace_sharer_retains_first_version_across_apply_and_reenable() ! {
	root := install_temp()
	defer { os.rmdir_all(root) or {} }
	top := '{"workspaces":["native","plain"],"chord":{"plugins":["native","plain"]}'
	install_write(root, 'repo/package.json', top + '}')!
	install_lib(root, '1.0.0', false)!
	install_sample(root, 'repo/plain', 'acme.plain', false)!
	install_write(root, 'repo/plain/package.json', '{}')!
	install_sample(root, 'repo/native', 'acme.native', false)!
	install_manifest(root, 'repo/native', '1', true)!
	f, first := stage_folder_installs(root, install_scope(['acme.native', 'acme.plain']), install_grant, install_prepare)!
	assert first.states[0].reference == 'lib-1-0-0'
	assert f.set_enabled('acme.native', false)!.states[0].reference == ''
	install_write(root, 'repo/package.json', top + ',"version":"2.0.0"}')!
	install_lib(root, '2.0.0', false)!
	assert f.apply()!.states.all(it.next == 'restart')
	r := f.set_enabled('acme.native', true)!
	assert r.states.all(it.next == 'restart')
	assert r.states[0].reference == 'lib-1-0-0'
	install_lib(root, '1.0.0', false)!
	assert f.apply()!.states.all(it.kind == 'ready')
	f.close()!
}

fn test_missing_worker_import_is_visible_without_any_session() ! {
	root := install_temp()
	defer { os.rmdir_all(root) or {} }
	install_sample(root, 'repo', 'ana.deps', true)!
	install_manifest(root, 'repo', '1.0.0', false)!
	install_lib(root, '1.0.0', false)!
	f, _ := stage_folder_installs(root, install_scope(['ana.deps']), install_grant, install_prepare)!
	install_manifest(root, 'repo', '2.0.0', false)!
	os.rmdir_all(os.join_path(root, 'plugins', 'repo', 'node_modules'))!
	r := f.apply()!
	assert r.states[0].reference == 'lib-1-0-0' && r.states[0].next == 'apply'
	assert r.workers.hosts.len == 0
	assert r.workers.unreported == [InstallFailure{'repo', 'missing_dependency', ['lib']}]
	assert !r.str().contains('private registry')
	install_lib(root, '2.0.0', false)!
	assert f.apply()!.states[0].reference == 'lib-2-0-0'
	f.close()!
}

struct FolderJudgment {
	label    string
	before   map[string]string
	after    map[string]string
	dirs     []string
	disabled []string
	next     string
	versions map[string]string
}

struct FolderJudgments {
	revision string
	cases    []FolderJudgment
}

fn test_pinned_acceptance_and_version_resolution_through_the_native_host() ! {
	text := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-folder-installs.json').to_string()
	data := json2.decode[FolderJudgments](text, strict: true)!
	assert data.revision == bundled()!.revision
	assert data.cases.len == 57
	for row in data.cases {
		root := install_temp()
		defer { os.rmdir_all(root) or {} }
		mut names := []string{}
		for dir in row.dirs {
			name := 'test.' + if dir == '' { 'one' } else { dir }
			names << name
			install_sample(root, if dir == '' { 'repo' } else { 'repo/' + dir }, name, false)!
		}
		for path, content in row.before { install_write(root, 'repo/' + path, content)! }
		// This comparison isolates install credit. The build succeeds even
		// when a package is absent, as for a dependency with no import.
		f, first := stage_folder_installs(root, install_scope(names), install_grant, fn (b InstallBuild) !string {
			return b.digest
		})!
		assert first.states.all(it.kind == 'ready'), row.label
		for name in row.disabled { f.set_enabled(name, false)! }
		for path, _ in row.before {
			if path !in row.after { os.rm(os.join_path(root, 'plugins', 'repo', path))! }
		}
		for path, content in row.after { install_write(root, 'repo/' + path, content)! }
		after := f.apply()!
		assert after.states.len == names.len
		assert after.states.all(it.next == row.next), row.label
		assert after.rebuilt.len == if row.next == '' { names.len } else { 0 }, row.label
		mut reader := InstallReader{ root: root, layer: 'plugins' }
		for i, dir in row.dirs {
			version := reader.version(if dir == '' { 'repo' } else { 'repo/' + dir }, 'lib')!
			assert version.present == (names[i] in row.versions), row.label
			assert version.value == row.versions[names[i]], row.label
		}
		f.close()!
	}
}

fn test_membership_generation_expiry_and_catalog_changes_fail_closed() ! {
	root := install_temp()
	defer { os.rmdir_all(root) or {} }
	scope := install_pair(root)!
	for denied in [
		InstallGrant{false, true, true, 1, 4102444800000},
		InstallGrant{true, false, true, 1, 4102444800000},
		InstallGrant{true, true, false, 1, 4102444800000},
		InstallGrant{true, true, true, 1, 1},
		InstallGrant{true, true, true, 0, 4102444800000},
	] {
		if _, _ := stage_folder_installs(root, scope, fn [denied] (_ InstallScope) InstallGrant {
			return denied
		}, fn (_ InstallBuild) !string { panic('unauthorized callback') }) {
			assert false
		}
	}
	revoke := os.join_path(root, 'withdrawn')
	f, _ := stage_folder_installs(root, scope, fn [revoke] (q InstallScope) InstallGrant {
		return InstallGrant{ ...install_grant(q), generation: if os.exists(revoke) { 2 } else { 1 } }
	}, fn [revoke] (b InstallBuild) !string {
		if b.versions['lib'] == '2' { os.write_file(revoke, 'changed')! }
		return install_prepare(b)!
	})!
	install_write(root, 'repo/package.json', '{"chord":{"plugins":["one","two"]},"dependencies":{"lib":"2"}}')!
	install_lib(root, '2', false)!
	if _ := f.apply() {
		assert false
	} else {
		assert err.msg() == install_refused
	}
	assert os.exists(revoke)
	os.rm(revoke)!
	if _ := f.inspect() {
		assert false
	}
	if _, _ := stage_folder_installs(root, install_scope(['ana.one', 'ana.three']), install_grant,
		install_prepare) {
		assert false
	}
}

fn test_prepare_cannot_publish_a_racing_install_or_part_of_a_group() ! {
	root := install_temp()
	defer { os.rmdir_all(root) or {} }
	scope := install_pair(root)!
	f, _ := stage_folder_installs(root, scope, install_grant, fn [root] (b InstallBuild) !string {
		if b.plugin == 'ana.two' {
			match b.versions['lib'] {
				'1' { install_lib(root, '2', false)! }
				'2' { return error('private process error') }
				else {}
			}
		}
		return install_prepare(b)!
	})!
	install_write(root, 'repo/package.json', '{"chord":{"plugins":["one","two"]},"dependencies":{"lib":"^1"}}')!
	install_lib(root, '1', false)!
	if _ := f.apply() {
		assert false
	} else {
		assert err.msg() == install_refused
	}
	assert f.inspect()!.states.all(it.reference == 'plain')
	failed := f.apply()!
	assert failed.rebuilt.len == 0
	assert failed.failures == [InstallFailure{'ana.two', 'build_failed', []}]
	assert failed.states.all(it.reference == 'plain' && it.next == 'apply')
	install_lib(root, '3', false)!
	assert f.apply()!.states.all(it.reference == 'lib-3' && it.kind == 'ready')
	install_write(root, 'repo/two/worker.ts', 'never executed')!
	if _ := f.recheck('ana.one') {
		assert false
	}
	f.close()!
}

fn test_install_metadata_bounds_links_and_ambiguous_keys() ! {
	root := install_temp()
	defer { os.rmdir_all(root) or {} }
	install_sample(root, 'repo', 'ana.deps', false)!
	install_manifest(root, 'repo', '1', false)!
	install_lib(root, '1', true)!
	f, _ := stage_folder_installs(root, install_scope(['ana.deps']), install_grant, install_prepare)!
	install_manifest(root, 'repo', '2', false)!
	install_lib(root, '2', false)!
	for raw in ['{"packages":{},"packages":{"":{"dependencies":{"lib":"2"}}}}', '{"packages":',
		u8(255).ascii_str()] {
		install_write(root, 'repo/package-lock.json', raw)!
		assert f.apply()!.states[0].next == 'apply'
	}
	install_write(root, 'repo/package-lock.json', ' '.repeat(install_limit + 1))!
	if _ := f.apply() {
		assert false
	}
	install_write(root, 'repo/package-lock.json', ' '.repeat(65537) + '{"packages":{"":{"dependencies":{"lib":"2"}}}}')!
	assert f.apply()!.states[0].reference == 'lib-2'
	for name in ['..', '../other', '@a/../../x', '@/lib', '@scope', 'a/b', r'a\b', '@org/con',
		'aux', 'bad:drive', 'name.', 'lib' + '\x00'] {
		assert !dependency_name(name)
	}
	install_write(root, 'repo/package.json', '{"chord":{"external":["../private"]}}')!
	if _ := f.apply() {
		assert false
	} else {
		assert err.msg() == install_refused
	}
	install_manifest(root, 'repo', '3', false)!
	$if !windows {
		// A dangling link must not be treated as a missing lockfile.
		file := os.join_path(root, 'plugins', 'repo', 'package-lock.json')
		os.rm(file)!
		os.symlink(os.join_path(root, 'missing'), file)!
		if _ := f.apply() {
			assert false
		}
		os.rm(file)!
	}
	install_lib(root, '3', true)!
	assert f.apply()!.states[0].reference == 'lib-3'
	install_write(root, 'repo/plugin.json', '{"name":"other.one","name":"ana.deps","title":"Demo","version":"1","description":"test"}')!
	if _, _ := stage_folder_installs(root, install_scope(['ana.deps']), install_grant, install_prepare) {
		assert false
	}
	f.close()!
}

fn test_install_versions_do_not_escape_the_approved_layer_or_shadow_an_unreadable_child() ! {
	root := install_temp()
	defer { os.rmdir_all(root) or {} }
	install_write(root, 'repo/package.json', '{}')!
	outside := os.join_path(root, 'node_modules', '@team', 'lib')
	os.mkdir_all(outside)!
	os.write_file(os.join_path(outside, 'package.json'), '{"version":"private"}')!
	mut first := InstallReader{ root: root, layer: 'plugins' }
	assert !first.version('repo', '@team/lib')!.present
	install_write(root, 'node_modules/@team/lib/package.json', '{"version":"shared"}')!
	mut second := InstallReader{ root: root, layer: 'plugins' }
	assert second.version('repo', '@team/lib')! == InstalledVersion{true, 'shared'}
	install_write(root, 'repo/node_modules/@team/lib/package.json', '{"version":null}')!
	mut third := InstallReader{ root: root, layer: 'plugins' }
	assert !third.version('repo', '@team/lib')!.present
}

fn test_independent_install_roots_keep_independent_decisions() ! {
	root := install_temp()
	defer { os.rmdir_all(root) or {} }
	for name in ['a', 'b'] {
		install_sample(root, name, 'ana.' + name, false)!
		install_write(root, name + '/package.json', '{"version":"1"}')!
	}
	f, _ := stage_folder_installs(root, install_scope(['ana.a', 'ana.b']), install_grant, install_prepare)!
	for name in ['a', 'b'] { install_write(root, name + '/package.json', '{"version":"2"}')! }
	install_write(root, 'a/package-lock.json', '{')!
	r := f.apply()!
	assert r.rebuilt == ['ana.b']
	assert r.states[0].next == 'apply' && r.states[1].next == ''
	install_write(root, 'a/package-lock.json', '{"lockfileVersion":1}')!
	assert f.apply()!.rebuilt == ['ana.a']
	f.close()!
}

fn test_folder_install_benchmark() ! {
	if os.getenv('HASHISH_FOLDER_INSTALL_BENCH') != '1' { return }
	root := install_temp()
	defer { os.rmdir_all(root) or {} }
	scope := install_pair(root)!
	install_lib(root, '1', true)!
	install_write(root, 'repo/package.json', '{"chord":{"plugins":["one","two"]},"dependencies":{"lib":"1"}}')!
	f, first := stage_folder_installs(root, scope, install_grant, install_prepare)!
	assert first.rebuilt == scope.plugins
	defer { f.close() or {} }
	mut results := map[string][]i64{}
	for i in 0 .. 33 {
		version := (i + 2).str()
		mut timer := time.new_stopwatch()
		unchanged := f.apply()!
		idle := timer.elapsed().nanoseconds()
		assert unchanged.rebuilt.len == 0 && unchanged.states.all(it.next == '')
		install_write(root, 'repo/package.json', '{"chord":{"plugins":["one","two"]},"dependencies":{"lib":"${version}"}}')!
		timer.restart()
		early := f.apply()!
		waiting := timer.elapsed().nanoseconds()
		assert early.rebuilt.len == 0 && early.states.all(it.next == 'apply')
		install_lib(root, version, true)!
		timer.restart()
		built := f.apply()!
		applied := timer.elapsed().nanoseconds()
		assert built.rebuilt == scope.plugins
		assert built.states.all(it.reference == 'lib-' + version)
		if i >= 3 {
			results['unchanged'] << idle
			results['pending'] << waiting
			results['accepted'] << applied
		}
	}
	println(json2.encode(results))
}
