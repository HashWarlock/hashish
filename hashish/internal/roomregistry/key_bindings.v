module roomregistry

import hashish.internal.contracts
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

fn key_binding(command string, layer string, key string, apple bool) !BoundKey {
	steps := shortcut_steps(key)!
	return BoundKey{command, layer, steps.map(it.text()).join(' '), steps.map(it.label(apple)).join(' ')}
}

// Apply an override only after parsing the complete entry. A broken
// addition must never retire a working shortcut from a lower layer.
fn key_change(before []BoundKey, command string, layer string, change KeyChange, apple bool) ![]BoundKey {
	if change.add.len > 32 || change.remove.len > 32 { return error(shortcut_error) }
	mut remove := map[string]bool{}
	for raw in change.remove { remove[shortcut_text(raw)!] = true }
	kept := before.filter(it.text !in remove)
	mut next := []BoundKey{}
	for raw in change.add {
		key := key_binding(command, layer, raw, apple)!
		if !kept.any(it.text == key.text) { next << key }
	}
	next << kept
	return next
}

fn key_table(view View, rules KeyRules, apple bool) !Bindings {
	mut problems := []KeyProblem{}
	mut groups := map[string][]BoundKey{}
	layers := ['admin', 'pi', 'person']
	mut count := 0
	for entry in view.entries {
		command := entry.item.key
		mut keys := []BoundKey{}
		for raw in entry.item.keys {
			// Registry composition already reports invalid defaults.
			key := key_binding(command, 'default', raw, apple) or { continue }
			keys << key
		}
		for layer in layers {
			change := match layer {
				'admin' { rules.admin[command] or { continue } }
				'pi' { rules.pi[command] or { continue } }
				else { rules.person[command] or { continue } }
			}
			keys = key_change(keys, command, layer, change, apple) or {
				problems << KeyProblem{command, layer}
				continue
			}
		}
		count += keys.len
		if count > 4096 { return error(shortcut_error) }
		for key in keys { groups[key.layer] << key }
	}
	mut ordered := []BoundKey{cap: count}
	for layer in ['person', 'pi', 'admin', 'default'] { ordered << groups[layer] }
	return Bindings{ordered, problems}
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
	if r.core.scope.kind != .commands || presses.len !in 1 .. 3 || presses.any(it.blocked()) {
		return error(refused)
	}
	first := presses[0]
	last := presses.last()
	view := r.read()!
	table := key_table(view, rules, apple)!
	for key in table.keys {
		steps := shortcut_steps(key.text)!
		if !contracts.shortcut_match(steps.len, steps[0].matches(first, apple),
			steps.last().matches(last, apple), presses.len, last.at_ms - first.at_ms, false) {
			continue
		}
		for entry in view.entries {
			if entry.item.key == key.command { return r.invoke_entry(entry, run) }
		}
		return error(refused)
	}
	return error(refused)
}
