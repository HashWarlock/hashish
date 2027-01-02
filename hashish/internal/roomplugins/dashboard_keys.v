module roomplugins

// The dashboard edits one personal alias per native action. A plugin's
// other keys, arguments, hidden defaults and unknown commands survive the
// write. Never send the private preference itself to the layout renderer.
import hashish.internal.contracts
import hashish.internal.model { field, registry_entries, str_field }
import hashish.internal.roomregistry
import hashish.internal.schema { schema_integer }
import json2

const dashboard_prefix = 'mod+shift+k '
const dashboard_codes = 'abcdefghijklmnopqrstuvwxyz1234567890'
const dashboard_actions = {
	'split-right': 'Split right'
	'split-down': 'Split down'
	'zoom': 'Zoom or restore'
	'details': 'View tile details'
	'library': 'Add a tile'
	'chat': 'Focus chat'
	'theme': 'Switch theme'
	'resize-left': 'Move divider left'
	'resize-right': 'Move divider right'
	'resize-up': 'Move divider up'
	'resize-down': 'Move divider down'
	'focus-left': 'Focus left'
	'focus-right': 'Focus right'
	'focus-up': 'Focus up'
	'focus-down': 'Focus down'
}

fn dashboard_letter(key string) string {
	text := roomregistry.shortcut_text(key) or { return '' }
	if !text.starts_with(dashboard_prefix) { return '' }
	last := text[dashboard_prefix.len..]
	return if last.len == 1 && dashboard_codes.contains(last) { last } else { '' }
}

// Only aliases created as plain strings under this dedicated namespace
// are editable. An argument-bearing binding belongs to the full editor.
fn dashboard_alias(input json2.Any) string {
	if input !is map[string]json2.Any { return '' }
	add := field(input.as_map(), 'add')
	if add !is []json2.Any { return '' }
	for item in add.as_array() {
		if item is string {
			letter := dashboard_letter(item)
			if letter != '' { return letter }
		}
	}
	return ''
}

fn dashboard_assignments(value map[string]json2.Any) map[string]string {
	mut assigned := map[string]string{}
	for action, _ in dashboard_actions {
		id := 'vroom.dashboard.' + action
		letter := dashboard_alias(field(value, id))
		if letter != '' && letter !in assigned { assigned[letter] = id }
	}
	return assigned
}

// Change just the editor's plain alias. Preserve other objects verbatim,
// including argument-bearing entries, explicit empty lists and removals.
// Refuse to overwrite an ambiguous selection imported by another client.
fn dashboard_edit(value map[string]json2.Any, command string, letter string) !json2.Any {
	mut next := map[string]json2.Any{}
	for name, entry in value {
		if name != command { next[name] = entry }
	}
	mut row := registry_entries(value, command).clone()
	mut add := []json2.Any{}
	mut found := false
	original := field(row, 'add')
	for item in if original is []json2.Any { original.as_array() } else { []json2.Any{} } {
		if item is string && dashboard_letter(item) != '' {
			if found { return error(personal_invalid) }
			found = true
			continue
		}
		if item is map[string]json2.Any && letter != ''
			&& dashboard_letter(str_field(item, 'key')) == letter {
			return error(personal_conflict)
		}
		add << item
	}
	if letter != '' { add << json2.Any(dashboard_prefix + letter) }
	if add.len == 0 && found {
		row.delete('add')
	} else if add.len > 0 {
		row['add'] = add
	}
	if row.len > 0 { next[command] = json2.Any(row) }
	return next
}

fn dashboard_key_view(row map[string]json2.Any) json2.Any {
	assigned := dashboard_assignments(field(row, 'value').as_map())
	mut actions := []json2.Any{}
	for action, title in dashboard_actions {
		id := 'vroom.dashboard.' + action
		mut letter := ''
		for candidate, target in assigned { if target == id { letter = candidate } }
		actions << json2.Any({'id': json2.Any(id), 'title': title, 'action': action, 'key': letter})
	}
	return {
		'revision': field(row, 'revision')
		'actions': actions
		'codes': dashboard_codes
		'apple': roomregistry.shortcut_label(dashboard_prefix.trim_space(), true) or { '' }
		'other': roomregistry.shortcut_label(dashboard_prefix.trim_space(), false) or { '' }
	}
}

pub fn dashboard_keys(root string, user string, save bool, args map[string]json2.Any) !json2.Any {
	if str_field(args, 'view') != 'shortcuts' || (!save && args.len != 1)
		|| (save && args.len != 4) { return error(personal_invalid) }
	row := personal_preference(root, user, false, {'key': json2.Any(commands_key)})!.as_map()
	if !save { return dashboard_key_view(row) }
	command := str_field(args, 'command')
	letter := str_field(args, 'key')
	revision, outside := schema_integer(field(args, 'revision'))
	if field(args, 'key') !is string || outside != 0 || !command.starts_with('vroom.dashboard.')
		|| command['vroom.dashboard.'.len..] !in dashboard_actions { return error(personal_invalid) }
	value := field(row, 'value')
	assigned := dashboard_assignments(value.as_map())
	taken := assigned[letter] or { '' }
	result := contracts.shortcut_assignment(revision, field(row, 'revision').i64(),
		letter == '' || (letter.len == 1 && dashboard_codes.contains(letter)), taken != '' && taken != command)
	if result == 0 { return error(personal_invalid) }
	if result == 1 { return error(personal_conflict) }
	next := dashboard_edit(value.as_map(), command, letter)!
	saved := personal_preference(root, user, true, {
		'key': json2.Any(commands_key)
		'version': 1
		'revision': revision
		'value': next
	})!
	return dashboard_key_view(saved.as_map())
}
