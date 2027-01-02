module roomplugins

import hashish.internal.model { encode, field, parse_json, sha }
import json2
import os
import rand

fn test_dashboard_shortcut_edit_preserves_every_other_entry_and_argument() ! {
	root := os.join_path(os.temp_dir(), 'hs-key-storage-' + rand.uuid_v4())
	defer { os.rmdir_all(root) or {} }
	user := sha('reader')
	id := 'vroom.dashboard.chat'
	text := '{"vroom.dashboard.chat":{"add":["f4",{"key":"mod+shift+k x","args":null},"mod+shift+k c"],"remove":["mod+shift+k z"]},"foreign.command":{"add":[],"remove":[]}}'
	personal_preference(root, user, true, {
		'key': json2.Any(commands_key)
		'version': 1
		'revision': 0
		'value': parse_json(text)!
	})!
	mut change := {'view': json2.Any('shortcuts'), 'command': id, 'revision': 1, 'key': 'x'}
	if _ := dashboard_keys(root, user, true, change) { assert false } else {
		assert err.msg() == personal_conflict
	}
	change['key'] = 'z'
	saved := dashboard_keys(root, user, true, change)!
	assert field(saved.as_map(), 'revision').int() == 2
	assert encode(saved).contains('"key":"z"') && !encode(saved).contains('foreign.command')
	read := {'key': json2.Any(commands_key)}
	row := personal_preference(root, user, false, read)!
	assert json2.encode(field(row.as_map(), 'value')) == json2.encode(parse_json(text.replace('k c', 'k z'))!)
	change['key'] = ''
	change['revision'] = 2
	cleared := dashboard_keys(root, user, true, change)!
	assert !encode(cleared).contains('"key":"z"')
	current := personal_preference(root, user, false, read)!
	assert json2.encode(field(current.as_map(), 'value')) == json2.encode(parse_json(text.replace(',"mod+shift+k c"', ''))!)
	assert encode(dashboard_edit(map[string]json2.Any{}, id, 'a')!) == '{"vroom.dashboard.chat":{"add":["mod+shift+k a"]}}'
	two := parse_json(text.replace('"f4"', '"mod+shift+k b"'))!
	if _ := dashboard_edit(two.as_map(), id, 'g') { assert false }
	assert encode(two).contains('mod+shift+k b')
}
