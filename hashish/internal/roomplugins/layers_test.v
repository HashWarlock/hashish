module roomplugins

import hashish.internal.model { field, str_field, string_list }
import json2
import os
import rand

struct SettingsCases {
	revision string
	defaults []State
	cases    []SettingsCase
}

struct SettingsCase {
	device   string
	user     string
	app      map[string]bool
	valid    bool
	changed  []State
	rejected []string
	waiting  []string
}

fn test_pinned_settings_layers_origins_and_rejections() ! {
	input := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-settings.json').to_string()
	fixtures := json2.decode[SettingsCases](input, strict: true)!
	assert fixtures.revision == bundled()!.revision
	assert fixtures.defaults.len == 44
	assert fixtures.cases.len == 49
	mut checked := 0
	for n, test in fixtures.cases {
		device := parse_device(test.device) or {
			assert !test.valid, 'device ${n}'
			continue
		}
		assert test.valid, 'unexpected admission ${n}'
		policy := device.compile(test.user)!
		app := Policy{}.preference_report('orders', PreferenceRecord{switches: test.app}, {},
			'inventory', [])
		report := policy.describe(app)!.as_map()
		assert field(report, 'rejected').as_array().map(str_field(it.as_map(), 'at')) == test.rejected, 'case ${n}'
		assert string_list(report, 'waiting') == test.waiting
		assert !json2.encode(report).contains('privateKey')
		mut expected := map[string]State{}
		for row in fixtures.defaults { expected[row.name] = row }
		for row in test.changed { expected[row.name] = row }
		for item in field(report, 'states').as_array() {
			row := item.as_map()
			name := str_field(row, 'name')
			assert name in expected
			entry := expected[name]
			assert str_field(row, 'source') == entry.source, 'case ${n}, ${name}'
			assert field(row, 'on').bool() == entry.on, 'case ${n}, ${name}'
			if name in preference_names {
				state := policy.selected(name, test.app)
				assert state.on == entry.on && state.source == entry.source
			}
			expected.delete(name)
			checked++
		}
		assert expected.len == 0
	}
	assert checked == 1848
}

fn test_strict_settings_are_bounded_and_value_free() ! {
	device := parse_device('// policy\n{"plugins":{"required":["pi.search",],},}')!
	policy := device.compile('{"key":"// /* escaped \\" */", /* note */ "plugins":{"on":["pi.context",],},}')!
	assert policy.issues == [Issue{'/', 'unknown key, ignored'}]
	assert policy.locks['pi.context'].source == 'file'
	for text in ['[]', 'null', '{"plugins":null}', '{"plugins":[1]}', '{"plugins":{"on":[false]}}',
		'{"plugins":{"off":"pi.search"}}', '{"plugins":{"on":[,]}}', '{,}', '{"plugins":{}/*/}',
		'{"plugins":{}} /*', '{"plugins":{}, "plugins":{}}', '{"plu\\u0067ins":{}, "plugins":{}}',
		'{"plugins":{"on":[],"on":[]}}', '{"plugins":{},"key":tru/* split */e}',
		'{"plugins":{"on":[' + '"pi.search",'.repeat(129) + ']}}', ' '.repeat(65535) + '{}',
		'{"bad":' + '['.repeat(15) + ']'.repeat(15) + '}', '{}[]'] {
		if _ := device.compile(text) { assert false, text.limit(40) }
	}
	for text in ['{"unknown":1}', '{"plugins":{"on":[]}}', '{"plugins":{"sources":[]}}',
		'{"plugins":{"deny":false}}','{"plugins":{"required":[false]}}'] {
		if _ := parse_device(text) { assert false }
	}
}

fn test_profiles_do_not_share_locks_and_a_failed_apply_cannot_modify_settings() ! {
	device := parse_device('{}')!
	other := parse_device('{"plugins":{"required":["pi.context"]}}')!
	original := device.compile('{}')!
	first := settings(original)
	second := settings(original)
	held := first.snapshot()
	toggled := device.compile('{"plugins":{"off":["pi.search"]}}')!
	assert !first.replace(toggled, false)
	assert !first.replace(other.compile('{}')!, true)
	assert first.snapshot().accessible('pi.context', {}, true)
	assert first.replace(toggled, true)
	assert !first.replace(toggled, true)
	assert !first.snapshot().accessible('pi.search', {}, true)
	assert !first.snapshot().accessible('pi.context', {}, true)
	assert held.accessible('pi.search', {}, true)
	assert second.snapshot().accessible('pi.search', {}, true)
	assert !second.snapshot().accessible('pi.search', {}, false)
	assert !first.snapshot().writable(['pi.context'], PreferenceChange{switches: {'pi.context':true}})
	assert first.replace(original, true)
	assert first.snapshot().accessible('pi.context', {}, true)
}

fn test_explicit_settings_files_cannot_disappear_or_be_redirected() ! {
	root := os.join_path(os.temp_dir(), 'vroom-settings-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	device := device_policy('')!
	if _ := device_policy('relative.json') { assert false }
	path := os.join_path(root, 'policy.json')
	if _ := device_policy(path) { assert false }
	if _ := device.switches(path) { assert false }
	os.write_file(path, '{"private-field":"fixture-token"}')!
	if _ := device_policy(path) { assert false } else { assert err.msg() == invalid_device }
	os.write_file(path, '{}')!
	$if !windows {
		link := os.join_path(root, 'edited.json')
		os.symlink(path, link)!
		if _ := device.switches(link) { assert false }
	}
	os.write_file(path, ' '.repeat(65536) + '{}')!
	if _ := device.switches(path) { assert false } else { assert err.msg() == invalid_switches }
}
