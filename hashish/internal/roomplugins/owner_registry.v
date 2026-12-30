module roomplugins

import hashish.internal.model
import json2

// The embedding host supplies declared command and registry IDs. No
// executable or command implementation travels on the control channel.
// Suppress a missing-provider report only when that exact registry was
// declared by an intentionally disabled plugin.
fn (d PanelView) bindings() !json2.Any {
	mut commands := map[string]string{}
	mut providers := map[string]bool{}
	mut blocked := map[string]bool{}
	mut uses := map[string][]string{}
	for i, row in d.rows {
		name := row.data.name
		if row.data.verdict != 'chosen' || name == '' { continue }
		state := d.report.rows[i].kind
		active := state in ['loaded', 'changed']
		for key in ['commands', 'provides', 'contributes'] {
			if key !in row.raw.as_map() { continue }
			values := source_value(row.raw, key)
			if values !is []json2.Any || values.as_array().len > 256 { return error(owner_invalid) }
			for atom in values.as_array() {
				if atom !is string || !source_safe_text(atom.str()) { return error(owner_invalid) }
				id := atom.str()
				if key == 'provides' && !id.starts_with(name + '.') { return error(owner_invalid) }
				if key == 'provides' && state == 'off' { blocked[id] = true }
				if !active { continue }
				match key {
					'commands' {
						if id in commands { return error(owner_invalid) }
						commands[id] = name
					}
					'provides' { providers[id] = true }
					else {
						if name !in uses[id] { uses[id] << name }
					}
				}
			}
		}
	}
	mut errors := []json2.Any{}
	for id, names in uses {
		if id in providers || id in blocked { continue }
		errors << json2.Any({
			'kind':  json2.Any('host')
			'error': json2.Any({
				'kind':     json2.Any('registry_undeclared')
				'registry': id
				'plugins':  model.strings_any(names)
			})
		})
	}
	mut listed := commands.keys()
	listed.sort()
	return {
		'commands': json2.Any(model.strings_any(listed))
		'errors':   errors
	}
}

// Resolve a fresh, authorized declaration inventory. A host must still
// enforce its own broker decision at the point it dispatches a command.
pub fn (v OwnerView) bindings() !string {
	mut h := v.hub
	h.gate.lock()
	defer { h.gate.unlock() }
	h.member(v.id)!
	h.refresh()!
	value := h.view.bindings()!
	if !h.live() { return error(owner_forbidden) }
	return model.encode(value)
}
