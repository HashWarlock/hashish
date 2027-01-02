module hashish

import json2
import time

fn test_role_checked_shortcut_against_live_room_command_registry() ! {
	user := 'sha256:' + 'a'.repeat(64)
	room := '00000000-0000-0000-0000-000000000001'
	registry := open_vroom_registry(user, 'billing', room, .commands, fn (_ VroomRegistryCheck) VroomRegistryGrant {
		return VroomRegistryGrant{true, true, true, 1, time.now().unix_milli() + 60000}
	})!
	defer { registry.close() or {} }
	rules := VroomKeyRules{
		person: {
			'split': VroomKeyChange{ add: ['mod+k s'], remove: ['mod+d'] }
		}
	}
	entry := VroomRegistryItem{ key: 'split', reference: 'tile', keys: ['mod+d'] }
	handle := registry.register(VroomRegistryOwner{ plugin: 'tiles' }, [entry])!
	first := VroomShortcutPress{ key: 'k', code: 'KeyK', ctrl: true, at_ms: 50 }
	last := VroomShortcutPress{ key: 's', code: 'KeyS', at_ms: 1050 }
	start := record_vroom_shortcut(VroomShortcutRecording{}, first, false)!
	finish := record_vroom_shortcut(start, last, false)!
	assert finish.text == 'mod+k s'
	assert registry.bindings(rules, false)!.keys[0].label == 'Ctrl+K S'
	assert vroom_shortcut_label(finish.text, true)! == '⌘K S'
	assert vroom_shortcut_text('MOD+K S')! == finish.text
	assert registry.shortcut(rules, false, [first, last], fn (item VroomRegistryEntry) !json2.Any {
		return item.item.reference
	})!.str() == 'tile'
	handle.remove()!
	if _ := registry.shortcut(rules, false, [first, last], fn (_ VroomRegistryEntry) !json2.Any {
		assert false
		return 'retired'
	}) {
		assert false
	}
}

fn test_public_key_preferences_preview_and_session_arguments() ! {
	user := 'sha256:' + 'b'.repeat(64)
	room := '00000000-0000-0000-0000-000000000002'
	registry := open_vroom_registry(user, 'billing', room, .commands, fn (_ VroomRegistryCheck) VroomRegistryGrant {
		return VroomRegistryGrant{true, true, true, 1, time.now().unix_milli() + 60000}
	})!
	defer { registry.close() or {} }
	registry.register(VroomRegistryOwner{plugin: 'tabs'}, [
		VroomRegistryItem{key:'open', reference:'tab', keys:['mod+t']},
	])!
	empty := read_vroom_key_entries('{}')!
	person := empty.edit(.add, 'open', 'mod+1', '{"tab":"first"}')!
	assert empty.changes_to(person)!.len == 1
	layers := VroomKeyLayers{person:person}
	keys := registry.key_preview(layers, false)!
	assert keys.keys[0].text == 'mod+1' && !json2.encode(keys).contains('first')
	assert vroom_shortcut_caps(keys.keys[0].text, false, 'row')!.contains('<kbd class="row">Ctrl</kbd>')
	if _ := vroom_shortcut_caps('mod+s',false,'row" onclick="run') { assert false }
	value := registry.shortcut_with_args(layers, false, [
		VroomShortcutPress{key:'1',code:'Digit1',ctrl:true},
	],fn (entry VroomRegistryEntry,args ?json2.Any) !json2.Any {
		data := args or { return error('Missing argument') }
		return data.as_map()[entry.item.reference]!
	})!
	assert value.str() == 'first'
}
