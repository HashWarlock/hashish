module roomregistry

import hashish.internal.contracts

pub struct Entry {
	// Tickets start over at one on every new registry. An entry is a
	// process-local handle, never a reusable credential in serialized data.
	instance string @[skip]
pub:
	owner  Owner
	item   Item
	place  int
	ticket i64
}

pub struct Conflict {
pub:
	key     string
	plugins []string
}

pub struct View {
pub mut:
	entries    []Entry
	conflicts  []Conflict
	busy       i64
	connection string
	parts      PartLayout
}

// A fresh value for every read. A caller may change its copy without
// affecting another reader, an authorization check or a later dispatch.
fn compose(kind Kind, rows []Entry) !View {
	mut view := View{}
	match kind {
		.server_runtime, .worker_runtime {
			view.entries << Entry{ owner: Owner{'pi', ''}, item: Item{ reference: kind.str() } }
		}
		.worker_busy {
			for row in rows {
				view.busy = contracts.facet_busy(view.busy, row.item.count)
				if view.busy < 0 { return error(refused) }
			}
		}
		.page_root, .worker_runners, .page_connection, .link_base, .key_rules, .command_menu,
		.key_log {
			report := kind in [.page_root, .worker_runners]
			for row in rows {
				match contracts.facet_first(view.entries.len > 0, row.item.reference == '', report) {
					1 { view.entries << row }
					2 { view.conflict('', view.entries[0], row) }
					else {}
				}
			}
			if kind == .page_connection {
				view.connection = if view.entries.len > 0 {
					view.entries[0].item.reference
				} else {
					'connecting'
				}
			}
		}
		.worker_runner_wraps, .link_opened {
			view.entries << rows
		}
		.page_head_scripts {
			for signed_out in [false, true] {
				for row in rows {
					if row.item.signed_out == signed_out { view.entries << row }
				}
			}
		}
		.page_holds {
			for row in rows {
				view.entries << Entry{ ...row, item: Item{ ...row.item, key: row.owner.plugin + ':' + row.place.str() } }
			}
		}
		.config_files {
			mut groups := map[string][]Entry{}
			for row in rows { groups[row.item.key] << row }
			for key, group in groups {
				view.entries << group
				if group.len > 1 { view.conflicts << Conflict{key, group.map(it.owner.plugin)} }
			}
		}
		.session_parts, .composer_parts { view.controls(kind, rows) }
		.components { view.components(local_records(rows)) }
		.request_types { view.keyed(kind, local_records(rows)) }
		.worker_refusals, .server_commands, .commands, .thing_pages, .workspace_pages,
		.interface_headings, .request_views, .person_views, .group_views, .modal_routes,
		.pi_settings, .make_elsewhere, .preference_views, .preference_sections, .profile_rows, .page_apps {
			view.keyed(kind, rows)
		}
	}
	return view
}

fn (mut view View) conflict(key string, winner Entry, other Entry) {
	view.conflicts << Conflict{key, [winner.owner.plugin, other.owner.plugin]}
}

// Object.fromEntries keeps a key's original position and last value.
// The two classes of component declarations form separate records.
fn local_records(rows []Entry) []Entry {
	mut indexes := map[string]int{}
	mut out := []Entry{}
	for row in rows {
		id := row.ticket.str() + '/' + row.item.replaces.str() + '/' + row.item.key
		if contracts.facet_key(id in indexes, true, false, false) == 2 {
			out[indexes[id]] = row
		} else {
			indexes[id] = out.len
			out << row
		}
	}
	return out
}

fn (mut view View) components(rows []Entry) {
	mut plain := map[string]bool{}
	mut overrides := map[string]bool{}
	mut indexes := map[string]int{}
	for overlay in [false, true] {
		for row in rows {
			key := row.item.key
			match contracts.facet_component(overlay, row.item.replaces, key in overrides, key in plain) {
				0 { continue }
				1 {
					indexes[key] = view.entries.len
					view.entries << row
				}
				2 { view.entries[indexes[key]] = row }
				else {
					view.conflict(key, view.entries[indexes[key]], row)
					continue
				}
			}
			if overlay { overrides[key] = true } else { plain[key] = true }
		}
	}
}

fn (mut view View) keyed(kind Kind, rows []Entry) {
	mut indexes := map[string]int{}
	mut groups := map[string][]Entry{}
	for row in rows {
		key := row.item.key
		id := if kind == .interface_headings { row.owner.plugin + '\x00' + key } else { key }
		match contracts.facet_key(id in indexes, false, kind == .worker_refusals, kind == .make_elsewhere) {
			1 {
				indexes[id] = view.entries.len
				view.entries << row
				if kind == .interface_headings { groups[key] << row }
			}
			2 { view.entries[indexes[id]] = row }
			3 { view.conflict(key, view.entries[indexes[id]], row) }
			else {}
		}
	}
	if kind == .interface_headings {
		view.entries.clear()
		for _, group in groups { view.entries << group }
	}
	if kind == .commands {
		for entry in view.entries {
			for binding in entry.item.keys {
				if !valid_binding(binding) {
					view.conflicts << Conflict{entry.item.key, [entry.owner.plugin]}
				}
			}
		}
	}
	if kind == .pi_settings {
		// Add a position to break ties. V's sort need not be stable.
		mut order := []Rank{}
		for i, entry in view.entries { order << Rank{entry.item.order, i} }
		order.sort_with_compare(compare_rank)
		original := view.entries.clone()
		view.entries.clear()
		for item in order { view.entries << original[item.place] }
	}
}

struct Rank {
	order int
	place int
}

fn compare_rank(a &Rank, b &Rank) int {
	if a.order < b.order { return -1 }
	if a.order > b.order { return 1 }
	return a.place - b.place
}
