module testing

import hashish.internal.contracts
import hashish.internal.model { str_field }
import hashish.internal.nativeicu
import json2

// Presentation only. Mutations go through HeldGroup and check a fresh
// revision. A source supplied by a provider cannot be removed by hand.
pub struct GroupLine {
pub:
	person     string
	name       string
	sources    string
	can_remove bool
	kept       bool
}

pub struct GroupSheet {
pub:
	manager string
	plugins []string
	rows    []GroupLine
}

fn roster_title(source map[string]json2.Any, titles map[string]string, mut plugins map[string]bool) string {
	plugin := str_field(source, 'plugin')
	name := str_field(source, 'name')
	mut key := plugin
	if name != '' {
		prefix := 'synced-groups/'
		if plugin != 'pi.things' || !name.starts_with(prefix) { return name }
		rest := name[prefix.len..]
		if !rest.contains('/') || rest.starts_with('/') { return name }
		key = rest.all_before('/')
	}
	plugins[key] = true
	return titles[key] or { key }
}

fn manager_line(manager map[string]json2.Any, path map[string]string, titles map[string]string, mut plugins map[string]bool) !string {
	match str_field(manager, 'kind') {
		'workspace' {
			name := path[str_field(manager, 'workspace')] or { return 'Managed by a workspace elsewhere' }
			return 'Managed by ' + name
		}
		'people' { return 'Managed by the owners' }
		'plugin' { return 'From ' + roster_title(manager, titles, mut plugins) }
		else { return error(unavailable) }
	}
}

struct GroupEntry {
	name string
mut:
	sources   []string
	removable bool
	kept      bool
}

// The caller supplies only workspace names already available on its
// path and the visible manifest titles. Keep one readable line per
// person, preserving the order in which the source labels occurred.
pub fn (state GroupState) sheet(path map[string]string, titles map[string]string) !GroupSheet {
	mut plugins := map[string]bool{}
	manager := manager_line(thing_args(state.managed_by)!, path, titles, mut plugins)!
	mut entries := map[string]GroupEntry{}
	mut people := []PersonOption{}
	for row in state.members {
		if row.person !in entries {
			entries[row.person] = GroupEntry{ name: row.name }
			people << PersonOption{PagePerson{row.person, row.name}, nativeicu.folded_name(row.name)!}
		}
		if entries[row.person].name != row.name { return error(unavailable) }
		source := thing_args(row.source)!
		text := match str_field(source, 'kind') {
			'manual', 'agent', 'person' { 'Added by hand' }
			'thing' { 'Through a share' }
			'plugin' { 'From ' + roster_title(source, titles, mut plugins) }
			else { '' }
		}
		if text != '' && text !in entries[row.person].sources {
			entries[row.person].sources << text
		}
		if row.removable {
			entries[row.person].removable = true
		} else {
			entries[row.person].kept = true
		}
	}
	people.sort_with_compare(person_order)
	mut rows := []GroupLine{cap: people.len}
	for each in people {
		id := each.row.person
		entry := entries[id]
		action := contracts.group_removal(state.can_change, entry.removable, entry.kept)
		rows << GroupLine{id, entry.name, entry.sources.join(' · '), action > 0, entry.kept}
	}
	mut keys := plugins.keys()
	keys.sort()
	return GroupSheet{manager, keys, rows}
}
