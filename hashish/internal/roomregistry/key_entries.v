module roomregistry

// Pi plugins/commands/key-entries.ts and keybindings-file.ts (MIT,
// docs/vroom/PI-LICENSE). Keep arguments as immutable JSON. The empty
// string means absent, distinct from null, false, 0 and an empty string.
import hashish.internal.contracts
import hashish.internal.model
import json2

const bad_key_shape = 'not a change of keys: an object with lists add and remove'

struct StoredKey {
	key    string
	object bool
	args   string
}

struct KeyEntry {
	add        []StoredKey
	remove     []string
	has_add    bool
	has_remove bool
}

// Use export_json only for the person's own editor or preference write.
// Neither formatting nor default serialization discloses arguments.
pub struct KeyEntries {
	rows map[string]KeyEntry @[skip]
}

pub fn (e KeyEntries) str() string {
	return 'KeyEntries(' + e.rows.len.str() + ')'
}

fn (entry KeyEntry) wire() !json2.Any {
	mut row := map[string]json2.Any{}
	if entry.has_add {
		mut add := []json2.Any{}
		for item in entry.add {
			if !item.object {
				add << json2.Any(item.key)
				continue
			}
			mut fields := {'key': json2.Any(item.key)}
			if item.args != '' {
				fields['args'] = model.parse_json(item.args) or { return error(key_format_error) }
			}
			add << json2.Any(fields)
		}
		row['add'] = add
	}
	if entry.has_remove { row['remove'] = model.strings_any(entry.remove) }
	return row
}

fn (e KeyEntries) wire() !json2.Any {
	mut entries := map[string]json2.Any{}
	for command, row in e.rows { entries[command] = row.wire()! }
	return entries
}

pub fn (e KeyEntries) export_json() !string {
	return model.encode(e.wire()!)
}

fn stored_key(item json2.Any, addition bool) !StoredKey {
	if item is string {
		if item.len !in 1 .. 65 { return error(bad_key_shape) }
		return StoredKey{key: item}
	}
	if !addition || item !is map[string]json2.Any { return error(bad_key_shape) }
	obj := item.as_map()
	key := model.str_field(obj, 'key')
	if key.len !in 1 .. 65 || obj.keys().any(it !in ['key', 'args']) { return error(bad_key_shape) }
	args := if 'args' in obj { model.render(model.field(obj, 'args'), .canonical) } else { '' }
	return StoredKey{key, true, args}
}

fn key_list(entry map[string]json2.Any, name string) ![]json2.Any {
	value := entry[name] or { return []json2.Any{} }
	if value !is []json2.Any { return error(bad_key_shape) }
	return value.as_array()
}

fn key_entry(raw json2.Any, file bool) !KeyEntry {
	if raw !is map[string]json2.Any { return error(bad_key_shape) }
	fields := raw.as_map()
	if fields.keys().any(it !in ['add', 'remove']) { return error(bad_key_shape) }
	added := key_list(fields, 'add')!
	removed := key_list(fields, 'remove')!
	if !contracts.shortcut_lists(added.len, removed.len, true) { return error(bad_key_shape) }
	mut add := []StoredKey{}
	mut remove := []string{}
	for value in added { add << stored_key(value, true)! }
	for value in removed { remove << stored_key(value, false)!.key }
	for i, item in add {
		if !valid_binding(item.key) { return error('add, key ${i + 1}: not a key') }
	}
	for i, text in remove {
		if !valid_binding(text) { return error('remove, key ${i + 1}: not a key') }
	}
	return KeyEntry{
		add: add
		remove: remove
		has_add: if file { 'add' in fields } else { add.len > 0 }
		has_remove: if file { 'remove' in fields } else { add.len == 0 || remove.len > 0 }
	}
}

// A bad import leaves the previous preference intact. In contrast, an
// invalid command in a shared layer only suppresses that command.
pub fn read_key_entries(text string) !KeyEntries {
	values := key_object(text, false)!
	mut rows := map[string]KeyEntry{}
	for command, value in values { rows[command] = key_entry(value, false)! }
	return KeyEntries{rows}
}

fn file_entries(values map[string]json2.Any) (KeyEntries, map[string]string) {
	mut rows := map[string]KeyEntry{}
	mut skipped := map[string]string{}
	for command, value in values {
		rows[command] = key_entry(value, true) or {
			skipped[command] = err.msg()
			continue
		}
	}
	return KeyEntries{rows}, skipped
}

// Preview one candidate file without changing the running generation.
pub fn read_key_file(text string) !(KeyEntries, map[string]string) {
	return file_entries(key_object(text, true)!)
}

pub enum KeyEdit {
	add
	drop_own
	remove
	restore
	reset
}

fn same_key_text(key string, canonical string) bool {
	return (shortcut_text(key) or { return false }) == canonical
}

// args_json is empty for a plain addition. To bind explicit null pass
// the four characters null. Edits always produce a new whole preference.
pub fn (e KeyEntries) edit(op KeyEdit, command string, key string, args_json string) !KeyEntries {
	if command == '$schema' || (op != .add && args_json != '') { return error(key_format_error) }
	mut rows := e.rows.clone()
	if op == .reset {
		rows.delete(command)
		return KeyEntries{rows}
	}
	if key.len > 64 { return error(key_format_error) }
	text := shortcut_text(key)!
	entry := e.rows[command] or { KeyEntry{} }
	mut add := entry.add.clone()
	mut remove := entry.remove.clone()
	match op {
		.add {
			action := contracts.shortcut_add(add.any(same_key_text(it.key, text)),
				remove.any(same_key_text(it, text)), args_json != '')
			if action == 0 { return e }
			if action == 1 {
				remove = remove.filter(!same_key_text(it, text))
			} else {
				if action == 3 { add = add.filter(!same_key_text(it.key, text)) }
				args := if args_json == '' { '' } else { model.render(key_json(args_json, false)!, .canonical) }
				add << StoredKey{key, args != '', args}
			}
		}
		.drop_own { add = add.filter(!same_key_text(it.key, text)) }
		.remove {
			if remove.any(same_key_text(it, text)) { return e }
			remove << key
		}
		.restore { remove = remove.filter(!same_key_text(it, text)) }
		.reset {}
	}
	if !contracts.shortcut_lists(add.len, remove.len, true) { return error(key_format_error) }
	if add.len == 0 && remove.len == 0 {
		rows.delete(command)
	} else {
		rows[command] = KeyEntry{add, remove, add.len > 0, remove.len > 0}
	}
	result := KeyEntries{rows}
	if result.export_json()!.len > key_file_limit { return error(key_format_error) }
	return result
}

fn (a KeyEntry) same_as(b KeyEntry) bool {
	if a.add.len != b.add.len || a.remove.len != b.remove.len { return false }
	for i, item in a.add {
		if item.args != b.add[i].args || !same_key_text(item.key, shortcut_text(b.add[i].key) or { return false }) {
			return false
		}
	}
	for i, text in a.remove {
		if !same_key_text(text, shortcut_text(b.remove[i]) or { return false }) { return false }
	}
	return true
}

// The editor explicitly requests this private import preview. A missing
// before or after member means the command was added or deleted.
pub fn (e KeyEntries) changes_to(after KeyEntries) ![]json2.Any {
	mut names := e.rows.keys()
	for name, _ in after.rows { if name !in e.rows { names << name } }
	names.sort()
	mut changes := []json2.Any{}
	for name in names {
		if name in e.rows && name in after.rows && e.rows[name].same_as(after.rows[name]) { continue }
		mut diff := {'command': json2.Any(name)}
		if name in e.rows { diff['before'] = e.rows[name].wire()! }
		if name in after.rows { diff['after'] = after.rows[name].wire()! }
		changes << json2.Any(diff)
	}
	return changes
}
