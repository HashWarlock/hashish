module roomplugins

import hashish.internal.model { field, parse_json, str_field }
import json2
import os
import rand
import time

struct SourceFixture {
	revision     string
	matrix       []string
	cases        []SourceScenario
	claims       []ClaimProjection
	repositories [][]string
}

struct ClaimProjection {
	a       string
	b       string
	held    bool
	refused []string
}

struct SourceScenario {
	name    string
	pending string
	interim string
	layer   string
	state   string
	wanted  string
	running string
}

fn installed_fixture() !SourceFixture {
	fixture := json2.decode[SourceFixture]($embed_file('testdata/installed.json').to_string(),
		strict: true
	)!
	assert fixture.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert fixture.cases.len == 6 && fixture.matrix.len == 512
	return fixture
}

fn source_git(repo string, version string) string {
	url := 'https://forge.test/team/' + repo
	return '{"request":"git:' + url + '","artifact":{"kind":"git","url":"' + url +
		'","ref":{"kind":"head"},"commit":"' + version.repeat(40) + '"}}'
}

fn test_pinned_installed_sources_matrix_and_repository_names() ! {
	fixture := installed_fixture()!
	for pair in fixture.repositories {
		assert source_repository(pair[0]) == pair[1]
	}
	approved := source_git('release', '1')
	app := source_declarations('{"app":[' + approved + ']}')!
	key := 'git:forge.test/team/release'
	pin := app.layers[1][key] or { return error('missing app') }
	other := source_declarations('{"app":[' + source_git('release', '2') + ']}')!.layers[1][key]!
	for i, expected in fixture.matrix {
		mask, prior, flags := i / 64, (i / 16) % 4, i % 16
		mut layers := []map[string]SourcePin{len: 4}
		for k in 1 .. 4 {
			if mask & (1 << (k - 1)) != 0 { layers[k][key] = pin }
		}
		sources := Sources{layers, if flags & 8 != 0 { [key] } else { []string{} }}
		effective := sources.effective(key)
		running := if flags & 1 != 0 { pin } else { other }
		old := if prior == 0 {
			InstalledRecord{}
		} else {
			InstalledRecord{
				pin:     pin
				layer:   prior
				running: running
				copy:    'current'
				stamp:   'intact'
				pending: if flags & 2 != 0 { 'install' } else { '' }
			}
		}
		complete := flags & 4 != 0
		mut idx := CopyIndex{
			copies: {
				key: [LocalCopy{'current', running, complete, false, false, ''}]
			}
			seen:   {
				'current': InspectedCopy{running, 'current', 'intact', ['sample.release'], ''}
			}
		}
		c := idx.choice(key, effective, old)
		if mask == 0 {
			assert expected == 'dropped' && c.step == 0
			continue
		}
		row := c.report(0, InstalledRecord{}).as_map()
		wanted := field(row, 'wanted')
		mark := if wanted is map[string]json2.Any {
			str_field(wanted.as_map(), 'commit')[..1]
		} else {
			'-'
		}
		actual := [str_field(row, 'layer'), effective.shadows.join(','), str_field(row, 'origin'),
			effective.admitted.str(), str_field(row, 'case'), mark, c.visible.str()].join('|')
		assert actual == expected, 'projection ' + i.str()
	}
}

fn source_temp() !string {
	dir := os.join_path(os.real_path(os.temp_dir()), 'installed-' + rand.uuid_v4())
	os.mkdir(dir, mode: 0o700)!
	return dir
}

fn install_fixture_copy(root string, id string, repo string, version string, name string, deps string) ! {
	dir := os.join_path(root, 'plugin-copies', id)
	os.mkdir_all(os.join_path(dir, 'package'), mode: 0o700)!
	os.write_file(os.join_path(dir, '.pi-roam-copy'), '1')!
	os.write_file(os.join_path(dir, 'copy.json'), source_git(repo, version).trim_right('}') +
		'},"source":"git:forge.test/team/' + repo + '","deps":"' + deps +
		'","provisional":false,"loadFailed":false}')!
	os.write_file(os.join_path(dir, 'package', 'plugin.json'), '{"name":"' + name +
		'","title":"Release","version":"1.0.0","description":"Review release."}')!
	os.write_file(os.join_path(dir, 'package', 'web.js'), 'throw Error("must never execute")')!
}

fn installed_follow(root string) !map[string]json2.Any {
	preview := inspect_installed(root, '', false)!.as_map()
	return inspect_installed(root, str_field(preview, 'review'), true)!.as_map()
}

fn source_row(result map[string]json2.Any, repo string) !map[string]json2.Any {
	for item in result['sources']!.as_array() {
		if str_field(item.as_map(), 'source') == 'git:forge.test/team/' + repo {
			return item.as_map()
		}
	}
	return error('missing source')
}

fn source_commit(row map[string]json2.Any, key string) string {
	value := field(row, key)
	if value !is map[string]json2.Any { return '' }
	return str_field(value.as_map(), 'commit')
}

fn exercise_unshadow(root string, i int, expected SourceScenario) ! {
	file := os.join_path(root, 'sources.json')
	app := source_git('release', '1')
	alternate := if i == 0 { app } else { source_git('release', '2') }
	other := if i == 3 { ',' + source_git('other', '1') } else { '' }
	os.write_file(file, '{"app":[' + app + ']}')!
	install_fixture_copy(root, 'original', 'release', '1', 'sample.release', 'installed')!
	first := source_row(installed_follow(root)!, 'release')!
	assert str_field(first, 'layer') == 'app'
	if i != 0 {
		name := if i == 3 { 'sample.replacement' } else { 'sample.release' }
		install_fixture_copy(root, 'override', 'release', '2', name, 'installed')!
	}
	if i == 3 { install_fixture_copy(root, 'other', 'other', '1', 'sample.release', 'installed')! }
	os.write_file(file, '{"file":[' + alternate + '],"app":[' + app + other + ']}')!
	running := source_row(installed_follow(root)!, 'release')!
	assert str_field(running, 'layer') == 'file'
	assert str_field(running, 'case') == 'current'
	assert source_commit(running, 'running') == if i == 0 { '1'.repeat(40) } else { '2'.repeat(40) }

	if i in [1, 4] { os.rmdir_all(os.join_path(root, 'plugin-copies', 'original'))! }
	if i == 2 { install_fixture_copy(root, 'original', 'release', '1', 'sample.release', 'none')! }
	os.write_file(file, '{"app":[' + app + other + ']}')!
	preview := source_row(inspect_installed(root, '', false)!.as_map(), 'release')!
	assert str_field(preview, 'case') == 'unshadowed'
	assert source_commit(preview, 'wanted') == '1'.repeat(40)
	if i == 0 {
		assert str_field(preview, 'action') == 'adopt'
	}
	if i != 0 {
		assert source_commit(preview, 'running') == ''
	}
	if i >= 4 {
		// Stop after the first durable commit, then open from disk again.
		before := read_installed(root)!
		plan := plan_sources(root, before)!
		staged := prepare_sources(root, before, plan, plan.review)!
		assert read_installed(root)! == staged
		if i == 5 { os.rmdir_all(os.join_path(root, 'plugin-copies', 'original'))! }
		interrupted := source_row(inspect_installed(root, '', false)!.as_map(), 'release')!
		assert str_field(interrupted, 'pending') == expected.pending
		assert str_field(interrupted, 'case') == expected.interim
		assert source_commit(interrupted, 'running') == ''
		if i == 5 {
			if _ := finish_sources(root, before, staged, plan) {
				assert false
			}
			assert read_installed(root)! == staged
		}
	}
	result := installed_follow(root)!
	row := source_row(result, 'release')!
	assert str_field(row, 'layer') == expected.layer, expected.name
	assert str_field(row, 'case') == expected.state
	assert source_commit(row, 'wanted') == expected.wanted
	assert source_commit(row, 'running') == expected.running
	assert str_field(row, 'pending') == ''
	assert str_field(row, 'failure') == ['', 'missing', 'dependencies', 'duplicate', 'missing',
		'missing'][i]
	if i == 3 {
		live := source_row(result, 'other')!
		assert str_field(live, 'copy') == 'other'
		assert str_field(live, 'case') == 'current'
	}
	assert installed_follow(root)!['applied']! == json2.Any(false)
	if i > 0 {
		assert str_field(row, 'copy') == ''
		assert row['plugins']!.as_array().len == 0
		if i == 3 { os.write_file(file, '{"app":[' + app + ']}')! }
		install_fixture_copy(root, 'original', 'release', '1', 'sample.release', 'installed')!
		retry := source_row(installed_follow(root)!, 'release')!
		assert source_commit(retry, 'running') == '1'.repeat(40)
	}
}

fn test_six_pinned_source_publication_and_recovery_cases() ! {
	for i, scenario in installed_fixture()!.cases {
		dir := source_temp()!
		defer { os.rmdir_all(dir) or {} }
		exercise_unshadow(dir, i, scenario)!
	}
}

fn test_pinned_name_projections() ! {
	fixture := installed_fixture()!
	assert fixture.claims.len == 18
	for claim in fixture.claims {
		mut choices := []SourceChoice{}
		if claim.held {
			choices << SourceChoice{
				key:       'held'
				old:       InstalledRecord{ copy: 'current' }
				candidate: InspectedCopy{ id: 'current', names: ['sample.alpha'] }
				visible:   true
			}
		}
		for key, name in {
			'a': claim.a
			'b': claim.b
		} {
			if name != '' {
				choices << SourceChoice{
					key:       key
					candidate: InspectedCopy{ id: key, names: [name] }
				}
			}
		}
		assert refused_names(choices).keys().sorted() == claim.refused
		assert refused_names(choices.reverse()).keys().sorted() == claim.refused
	}
}

fn test_promotion_cannot_reuse_an_owner_copy_even_after_restart() ! {
	dir := source_temp()!
	defer { os.rmdir_all(dir) or {} }
	file := os.join_path(dir, 'sources.json')
	declaration := '[' + source_git('release', '1') + ']'
	install_fixture_copy(dir, 'original', 'release', '1', 'sample.release', 'installed')!
	os.write_file(file, '{"app":' + declaration + '}')!
	assert str_field(installed_follow(dir)!, 'status') == 'ready'
	os.write_file(file, '{"admin":' + declaration + ',"file":' + declaration + ',"app":' +
		declaration + ',"allow":[]}')!
	for _ in 0 .. 2 {
		row := source_row(installed_follow(dir)!, 'release')!
		assert str_field(row, 'layer') == 'admin'
		assert str_field(row, 'failure') == 'missing'
		assert str_field(row, 'copy') == ''
		assert source_commit(row, 'running') == ''
	}
	install_fixture_copy(dir, 'managed', 'release', '1', 'sample.release', 'installed')!
	manager := source_row(installed_follow(dir)!, 'release')!
	assert str_field(manager, 'copy') == 'managed'
	os.write_file(file, '{"file":' + declaration + ',"app":' + declaration + ',"allow":[]}')!
	denied := source_row(installed_follow(dir)!, 'release')!
	assert str_field(denied, 'failure') == 'denied'
	assert source_commit(denied, 'running') == ''
	assert str_field(denied, 'copy') == ''
	os.write_file(file, '{}')!
	assert installed_follow(dir)!['sources']!.as_array().len == 0
	assert read_installed(dir)!.records.len == 0
}

fn test_review_is_bound_to_manifest_bytes_and_prior_revision() ! {
	dir := source_temp()!
	defer { os.rmdir_all(dir) or {} }
	os.write_file(os.join_path(dir, 'sources.json'), '{"app":[' + source_git('release', '1') + ']}')!
	install_fixture_copy(dir, 'original', 'release', '1', 'sample.release', 'installed')!
	first := inspect_installed(dir, '', false)!.as_map()
	assert !os.exists(os.join_path(dir, '.hashstack'))
	review := str_field(first, 'review')
	install_fixture_copy(dir, 'original', 'release', '1', 'sample.changed', 'installed')!
	if _ := inspect_installed(dir, review, true) {
		assert false
	} else {
		assert err.msg() == source_conflict
	}
	assert !os.exists(os.join_path(dir, '.hashstack'))
	before := read_installed(dir)!
	plan := plan_sources(dir, before)!
	staged := prepare_sources(dir, before, plan, plan.review)!
	if _ := prepare_sources(dir, before, plan, plan.review) {
		assert false
	}
	assert read_installed(dir)! == staged
	next := finish_sources(dir, before, staged, plan)!
	if _ := finish_sources(dir, before, staged, plan) {
		assert false
	}
	assert read_installed(dir)! == next
	assert installed_follow(dir)!['applied']! == json2.Any(false)
}

fn test_ambiguous_missing_and_modified_installations() ! {
	dir := source_temp()!
	defer { os.rmdir_all(dir) or {} }
	spec := source_git('release', '1')
	os.write_file(os.join_path(dir, 'sources.json'), '{"app":[' + spec + ']}')!
	for id in ['copy-a', 'copy-b'] {
		install_fixture_copy(dir, id, 'release', '1', 'sample.release', 'installed')!
	}
	assert str_field(source_row(installed_follow(dir)!, 'release')!, 'failure') == 'ambiguous'
	record := os.join_path(dir, 'plugin-copies', 'copy-b', 'copy.json')
	original := os.read_file(record)!
	for corrupted in [
		original.replace('git:forge.test/team/release', 'git:forge.test/team/other'),
		original.replace('"loadFailed":false', '"loadFailed":true'),
		original.replace('"provisional":false', '"provisional":true'),
		original.replace('"loadFailed":false', '"loadFailed":true,"loadFailed":false'),
	] {
		os.write_file(record, corrupted)!
		assert str_field(source_row(installed_follow(dir)!, 'release')!, 'copy') == 'copy-a'
	}
	os.rm(os.join_path(dir, 'plugin-copies', 'copy-a', '.pi-roam-copy'))!
	assert str_field(source_row(installed_follow(dir)!, 'release')!, 'copy') == ''
}

fn test_refuse_invalid_sources_without_disclosing_untrusted_metadata() ! {
	spec := source_git('release', '1')
	for text in ['{"app":1}', '{"app":[],"app":[]}', '{"app":[' + spec + ',' + spec + ']}',
		'{"allow":["npm:*","https://forge.test"]}', '{"allow":["dir:../plugins"]}',
		'{"app":[' + spec.replace('https://', 'https://hidden@') + ']}',
		'{"app":[' + spec.replace('team/release', 'team/../hidden') + ']}',
		'{"app":[' + spec.replace('team/release', 'team/release?secret=hidden') + ']}',
		'{"app":[' + spec.replace('1111', 'abcdq') + ']}',
		'{"app":[{"request":"npm:other","artifact":{"kind":"npm","name":"release","version":"2.0.0"}}]}'] {
		if _ := source_declarations(text) {
			assert false, text
		}
	}
	dir := source_temp()!
	defer { os.rmdir_all(dir) or {} }
	os.write_file(os.join_path(dir, 'sources.json'), '{"app":[{"secret":"hidden"}]}')!
	if _ := installed_report(os.dir(dir), os.file_name(dir), '', false) {
		assert false
	} else {
		assert err.msg() == source_invalid
	}
	if _ := installed_report(dir, '../other', '', false) {
		assert false
	}
	$if !windows {
		outside := source_temp()!
		defer { os.rmdir_all(outside) or {} }
		os.write_file(os.join_path(dir, 'sources.json'), '{"app":[' + spec + ']}')!
		install_fixture_copy(outside, 'outside', 'release', '1', 'sample.outside', 'installed')!
		os.symlink(os.join_path(outside, 'plugin-copies'), os.join_path(dir, 'plugin-copies'))!
		if _ := inspect_installed(dir, '', false) {
			assert false
		}
	}
}

fn test_installed_sources_timing() ! {
	if os.getenv('HASHISH_SOURCE_BENCH') != '1' { return }
	dir := source_temp()!
	defer { os.rmdir_all(dir) or {} }
	app := source_git('release', '1')
	override := source_git('release', '2')
	install_fixture_copy(dir, 'original', 'release', '1', 'sample.release', 'installed')!
	install_fixture_copy(dir, 'override', 'release', '2', 'sample.release', 'installed')!
	for i in 0 .. 110 {
		layers := if i % 2 == 0 { '' } else { ',"file":[' + override + ']' }
		os.write_file(os.join_path(dir, 'sources.json'), '{"app":[' + app + ']' + layers + '}')!
		mut clock := time.new_stopwatch()
		view := inspect_installed(dir, '', false)!.as_map()
		review := clock.elapsed().microseconds()
		clock.restart()
		result := inspect_installed(dir, str_field(view, 'review'), true)!.as_map()
		follow := clock.elapsed().microseconds()
		clock.restart()
		reopened := inspect_installed(dir, '', false)!.as_map()
		restart := clock.elapsed().microseconds()
		assert result['applied']! == json2.Any(true)
		assert str_field(result, 'review') == str_field(reopened, 'review')
		assert source_commit(source_row(reopened, 'release')!, 'running') ==
			if i % 2 == 0 { '1'.repeat(40) } else { '2'.repeat(40) }
		if i >= 10 { println('Installed sample ${review} ${follow} ${restart}') }
	}
}
