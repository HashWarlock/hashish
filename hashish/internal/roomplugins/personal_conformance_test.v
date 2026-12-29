module roomplugins

import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, sha, str_field }
import hashish.internal.schema { schema_integer }
import json2
import os
import rand

fn size_string(value json2.Any) bool {
	return value is string
}

fn size_number(value json2.Any) bool {
	num, outside := schema_integer(value)
	return outside == 0 && num >= 1 && num <= 3
}

fn size_migration(value json2.Any, from i64) !json2.Any {
	if from == 1 && value is string && value == 'large' { return json2.Any(3) }
	return json2.Any(1)
}

fn test_declared_preferences_against_pinned_facet_and_store() ! {
	text := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-personal-preferences.json').to_string()
	fixtures := parse_json(text)!.as_array()
	assert fixtures.len == 93
	assert replay_preferences(fixtures)! == 28
}

fn test_original_personal_preference_contracts() ! {
	text := $embed_file('@VMODROOT/hashish/internal/roomplugins/testdata/pi-preference-contracts.json').to_string()
	data := parse_json(text)!.as_map()
	assert str_field(data, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert field(data, 'controls').as_array().len == 4
	groups := field(data, 'groups').as_array()
	assert groups.len == 4
	for i, group in groups {
		steps := field(group.as_map(), 'steps').as_array()
		assert steps.len == [5, 15, 5, 11][i]
		assert replay_preferences(steps)! == [0, 2, 0, 3][i], str_field(group.as_map(), 'title')
	}
	println('Matched 36 steps in four Pi preference contracts with private SQLite stores.')
}

fn replay_preferences(fixtures []json2.Any) !int {
	root := os.join_path(os.temp_dir(), 'hs-personal-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	old := PersonalDefinition{ key: 'test.preferences.size', version: 1, fallback: 'small', validate: size_string }
	next := PersonalDefinition{ key: old.key, version: 2, fallback: 1, validate: size_number, migrate: size_migration }
	malformed := PersonalDefinition{ key: 'test.preferences.invalid', version: 1, fallback: 'x' }
	mut revisions := map[string]int{}
	mut refused := 0
	for fixture in fixtures {
		f := fixture.as_map()
		key := str_field(f, 'key')
		version := field(f, 'version').i64()
		value := field(f, 'value')
		want := field(f, 'result')
		label := encode(fixture)
		match str_field(f, 'type') {
			'restart' {
				// Each request opens and closes SQLite. Only the expected
				// revision survives in the test. The next read must match.
				assert revisions.len == 1 && revisions.values()[0] == 1
			}
			'access' {
				assert contracts.personal_access(str_field(f, 'kind') == 'person', true, true) == field(f, 'allowed').bool(), label
			}
			'key' { assert personal_key(key) == field(f, 'allowed').bool(), label }
			'wire' { assert encode(next.wire(version, value)) == encode(want), label }
			'effective' {
				assert encode(next.effective(PersonalRow{version, 1, value})) == encode(want), label
			}
			'request' {
				mut definitions := personal_definitions()
				definitions << malformed
				match str_field(f, 'schema') {
					'old' { definitions << old }
					'next' { definitions << next }
					else {}
				}
				user := sha(str_field(f, 'person'))
				scope := user + key
				query := { 'key': json2.Any(key) }
				write := field(f, 'write')
				if write is map[string]json2.Any {
					mut args := write.clone()
					args['key'] = key
					args['revision'] = revisions[scope]
					if saved := personal_request(root, user, true, args, definitions) {
						assert field(f, 'accepted').bool(), label
						revisions[scope]++
						assert field(saved.as_map(), 'revision').int() == revisions[scope], label
					} else {
						assert !field(f, 'accepted').bool(), label
						refused++
					}
				}
				got := personal_request(root, user, false, query, definitions)!.as_map()
				assert str_field(got, 'key') == key, label
				assert field(got, 'version').i64() == field(want.as_map(), 'version').i64(), label
				assert encode(field(got, 'value')) == encode(field(want.as_map(), 'value')), label
				revision := if field(got, 'version').int() == 0 { 0 } else { revisions[scope] }
				assert field(got, 'revision').int() == revision, label
			}
			else { assert false, label }
		}
	}
	return refused
}
