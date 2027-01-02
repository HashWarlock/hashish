module roomregistry

import hashish.internal.contracts
import hashish.internal.model
import json2

pub struct KeyChange {
pub:
	add    []string
	remove []string
}

pub struct KeyRules {
pub:
	admin  map[string]KeyChange
	pi     map[string]KeyChange
	person map[string]KeyChange
}

pub struct BoundKey {
pub:
	command string
	layer   string
	text    string
	label   string
}

pub struct KeyProblem {
pub:
	command string
	layer   string
}

pub struct Bindings {
pub:
	keys     []BoundKey
	problems []KeyProblem
}

// Keep argument-bearing bindings separate from the display table.
struct PendingKey {
	BoundKey
	args string
}

pub struct KeyLayers {
pub:
	admin  KeyEntries
	pi     KeyEntries
	person KeyEntries
}

fn plain_layer(changes map[string]KeyChange) KeyEntries {
	mut rows := map[string]KeyEntry{}
	for command, change in changes {
		// One entry past the plain API limit is enough to retain the
		// validation error without allocating a user-sized conversion.
		add := if change.add.len > 33 { change.add[..33] } else { change.add }
		rows[command] = KeyEntry{
			add: add.map(StoredKey{key: it})
			remove: change.remove
		}
	}
	return KeyEntries{rows}
}

fn (rules KeyRules) layers() KeyLayers {
	return KeyLayers{plain_layer(rules.admin), plain_layer(rules.pi), plain_layer(rules.person)}
}

fn key_binding(command string, layer string, key StoredKey, apple bool) !PendingKey {
	steps := shortcut_steps(key.key)!
	preview := BoundKey{command, layer, steps.map(it.text()).join(' '), steps.map(it.label(apple)).join(' ')}
	return PendingKey{preview, key.args}
}

// Apply an override only after parsing the complete entry. A broken
// addition must never retire a working shortcut from a lower layer.
fn key_change(before []PendingKey, command string, layer string, change KeyEntry, apple bool,
	stored bool) ![]PendingKey {
	if !contracts.shortcut_lists(change.add.len, change.remove.len, stored) { return error(shortcut_error) }
	mut remove := map[string]bool{}
	for raw in change.remove { remove[shortcut_text(raw)!] = true }
	kept := before.filter(it.text !in remove)
	mut next := []PendingKey{}
	for raw in change.add {
		key := key_binding(command, layer, raw, apple)!
		if !kept.any(it.text == key.text) { next << key }
	}
	next << kept
	return next
}

fn pending_keys(view View, rules KeyLayers, apple bool, stored bool) !([]PendingKey, []KeyProblem) {
	mut problems := []KeyProblem{}
	mut groups := map[string][]PendingKey{}
	layers := ['admin', 'pi', 'person']
	mut count := 0
	for entry in view.entries {
		command := entry.item.key
		mut keys := []PendingKey{}
		for raw in entry.item.keys {
			// Registry composition already reports invalid defaults.
			key := key_binding(command, 'default', StoredKey{key: raw}, apple) or { continue }
			keys << key
		}
		for layer in layers {
			change := match layer {
				'admin' { rules.admin.rows[command] or { continue } }
				'pi' { rules.pi.rows[command] or { continue } }
				else { rules.person.rows[command] or { continue } }
			}
			keys = key_change(keys, command, layer, change, apple, stored) or {
				problems << KeyProblem{command, layer}
				continue
			}
		}
		count += keys.len
		if count > 4096 { return error(shortcut_error) }
		for key in keys { groups[key.layer] << key }
	}
	mut ordered := []PendingKey{cap: count}
	for layer in ['person', 'pi', 'admin', 'default'] { ordered << groups[layer] }
	return ordered, problems
}

fn key_table(view View, rules KeyRules, apple bool) !Bindings {
	ordered, problems := pending_keys(view, rules.layers(), apple, false)!
	return Bindings{ordered.map(it.BoundKey), problems}
}

pub fn (r Registry) key_preview(rules KeyLayers, apple bool) !Bindings {
	if r.core.scope.kind != .commands { return error(refused) }
	ordered, problems := pending_keys(r.read()!, rules, apple, true)!
	return Bindings{ordered.map(it.BoundKey), problems}
}

pub fn (r Registry) bindings(rules KeyRules, apple bool) !Bindings {
	if r.core.scope.kind != .commands { return error(refused) }
	return key_table(r.read()!, rules, apple)
}

// Supply only completed presses accepted by the current command scope.
// Re-read live contributions even if a preview was shown. Invoke exactly the
// winning registration so its replacement cannot inherit an old selection.
pub fn (r Registry) shortcut(rules KeyRules, apple bool, presses []ShortcutPress,
	run fn (Entry) !json2.Any) !json2.Any {
	return r.dispatch_key(rules.layers(), apple, presses, false,
		fn [run] (entry Entry, _ ?json2.Any) !json2.Any {
			return run(entry)!
		})
}

pub fn (r Registry) shortcut_with_args(rules KeyLayers, apple bool, presses []ShortcutPress,
	run fn (Entry, ?json2.Any) !json2.Any) !json2.Any {
	return r.dispatch_key(rules, apple, presses, true, run)
}

fn (r Registry) dispatch_key(rules KeyLayers, apple bool, presses []ShortcutPress, stored bool,
	run fn (Entry, ?json2.Any) !json2.Any) !json2.Any {
	if r.core.scope.kind != .commands || presses.len !in 1 .. 3 || presses.any(it.blocked()) {
		return error(refused)
	}
	first := presses[0]
	last := presses.last()
	view := r.read()!
	keys, _ := pending_keys(view, rules, apple, stored)!
	for key in keys {
		steps := shortcut_steps(key.text)!
		if !contracts.shortcut_match(steps.len, steps[0].matches(first, apple),
			steps.last().matches(last, apple), presses.len, last.at_ms - first.at_ms, false) {
			continue
		}
		for entry in view.entries {
			if entry.item.key != key.command { continue }
			args := key.args
			return r.invoke_entry(entry, fn [run, args] (selected Entry) !json2.Any {
				if args == '' { return run(selected, none)! }
				return run(selected, model.parse_json(args)!)!
			})
		}
		return error(refused)
	}
	return error(refused)
}
