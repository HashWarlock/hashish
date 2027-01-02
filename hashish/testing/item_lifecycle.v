module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

// The allow-list is fixed across restarts. Retire each removed line so a
// restart cannot reopen a deleted workspace from the original fixture.
fn (v &PeopleView) live_place(at string) bool {
	return v.known(at) && 'archive/' + at !in v.docs
}

fn (v &PeopleView) stamp(at string) !i64 {
	doc := v.docs['archive/' + at] or { return 0 }
	return people_time(field(doc.as_map(), 'stamp'))!
}

fn (v &PeopleView) validate_lines() ! {
	ids := v.workspace_ids()
	if ids.len > 128 { return error(unavailable) }
	for at in ids {
		parent := v.parent_of(at)
		if !v.known(at) { continue }
		if !v.below(at, v.config.pi) || !v.known(parent) || (v.live_place(at) && !v.live_place(parent)) {
			return error(unavailable)
		}
	}
}

fn (v &PeopleView) validate_line(key string, row map[string]json2.Any) ! {
	at := str_field(row, 'workspace')
	if at !in v.config.workspaces && 'workspace/' + at !in v.docs { return error(unavailable) }
	if key == 'archive/' + at {
		stamp := v.stamp(at)!
		if row.len != 2 || !v.known(at) || stamp <= 0 || ('archiveClock' in v.docs && stamp > v.archive_watermark()!) || ('archiveClock' !in v.docs && stamp > i64(v.before.revision) + 1) {
			return error(unavailable)
		}
	} else if key != 'removed/' + at || row.len != 1 {
		return error(unavailable)
	}
}

fn (mut v PeopleView) set_archived(args map[string]json2.Any) !json2.Any {
	at := str_field(args, 'workspace')
	parent := str_field(args, 'parent')
	if args.len != 3 || field(args, 'archived') !is bool || !v.known(at) || at == v.config.pi || !v.known(parent) || at == parent {
		return error(unavailable)
	}
	wanted := field(args, 'archived') == json2.Any(true)
	action := v.archive_plan(parent, at, wanted)!
	match action {
		1 {}
		2 {
			// Stamp only rows still live, preserving independent archives.
			stamp := v.next_archive()!
			for place in v.workspace_ids() {
				if !v.live_place(place) || !v.below(place, at) { continue }
				v.docs['archive/' + place] = json2.Any({
					'workspace': json2.Any(place)
					'stamp':     stamp
				})
			}
			v.close_archived_requests()!
		}
		3 {
			// Decide who can receive an end before unarchiving the branch.
			for v.sweep_elevations()! > 0 {
			}
			stamp := v.stamp(at)!
			for place in v.workspace_ids() {
				if contracts.item_restore(v.below(at, place), v.below(place, at), v.stamp(place)!, stamp) {
					v.docs.delete('archive/' + place)
				}
			}
			v.restore_sessions()!
		}
		else { return error(unavailable) }
	}
	return json2.Any({
		'archived': json2.Any(wanted)
	})
}

// The bounded fixture publishes the entire cut in one checked commit.
// Refuse a cut over the Chord edit limit without publishing a partial one.
fn (mut v PeopleView) remove_branch(args map[string]json2.Any, staged bool) ! {
	queued := v.config.workspace_jobs || v.removal_worker
	defer_rows := staged || queued
	at := str_field(args, 'workspace')
	parent := v.parent_of(at)
	if args.len != 1 + int('parent' in args) || !contracts.workspace_cut(v.known(at), at == v.config.pi, 'parent' in args, str_field(args, 'parent') == parent) {
		return error(unavailable)
	}
	mut cut := map[string]bool{}
	for place in v.workspace_ids() {
		if v.known(place) && v.below(place, at) { cut[place] = true }
	}
	if queued { v.queue_sweep(at, cut)! }
	mut groups := []string{}
	mut items := []string{}
	for key, doc in v.docs {
		row := doc.as_map()
		if key.starts_with('thing/') && contracts.pending_cut(false, false, str_field(row, 'workspace') in cut) {
			items << str_field(row, 'thing')
		} else if key.starts_with('group/') && str_field(field(row, 'managedBy').as_map(), 'workspace') in cut {
			groups << str_field(row, 'group')
		}
	}
	for id in groups { v.delete_group(id)! }
	for id in items { v.erase_item(id)! }
	for key in v.docs.keys() {
		row := v.row(key)!
		if key.starts_with('role/') || key.starts_with('elevation/') {
			party := field(row, 'party').as_map()
			if key.starts_with('elevation/') && str_field(row, 'at') in cut {
				v.tell_end(row, Actor{}, true, false, str_field(party, 'session') in cut)!
			}
			if defer_rows && key.starts_with('elevation/') && str_field(row, 'at') in cut && str_field(row, 'at') != at
				&& str_field(party, 'session') !in cut {
				v.detach_session(row)!
			}
			if str_field(row, 'at') in cut || str_field(party, 'session') in cut {
				v.docs.delete(key)
			}
		} else if (key.starts_with('detached/') || key.starts_with(approval_prefix) || key.starts_with(end_prefix)) && str_field(row, 'session') in cut {
			v.docs.delete(key)
		} else if key.starts_with('request/') && request_session(row) in cut {
			v.docs.delete(key)
		} else if (key.starts_with('switch/') || key.starts_with('invite/') || key.starts_with('request/')) && str_field(row, 'workspace') in cut {
			v.docs.delete(key)
		}
	}
	for place, _ in cut {
		v.remove_row_settings(place)
		v.docs.delete('archive/' + place)
		v.docs.delete('private/' + place)
		v.docs.delete('hidden/' + place)
		v.docs.delete('made/' + place)
		// A child row may outlive a staged cut. The removal marker
		// makes it unreachable until a sweep deletes both records.
		retain := defer_rows && place != at && place !in v.config.workspaces && 'workspace/' + place in v.docs
		if !retain { v.docs.delete('workspace/' + place) }
		if !retain && place !in v.config.workspaces { continue }
		v.docs['removed/' + place] = json2.Any({
			'workspace': json2.Any(place)
		})
	}
}
