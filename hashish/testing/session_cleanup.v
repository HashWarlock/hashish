module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

// Split a subtree removal at the sweep boundary for recovery tests.
// A cut revokes access immediately. Detached session references and
// tombstones for child workspaces can wait for the explicit sweep.
// Durable removals own their retained rows even after a store reload.
pub fn (t TestThings) cut_workspace(workspace string, ctx context.Context) ! {
	if t.request('cutWorkspace', encode({
		'workspace': json2.Any(workspace)
	}), ctx)! != 'null' {
		return error(unavailable)
	}
}

// Drain at most one bounded batch. Startup drains detached sessions.
// A registered workspace cut on its own waits for an explicit sweep.
pub fn (t TestThings) sweep_workspace_cuts(ctx context.Context) !int {
	return t.request('sweepCuts', '{}', ctx)!.int()
}

fn (mut v PeopleView) sweep_cuts() int {
	mut reserved := map[string]bool{}
	for key, data in v.docs {
		if key.starts_with(sweep_prefix) {
			for id, _ in field(data.as_map(), 'nodes').as_map() { reserved[id] = true }
		}
	}
	mut n := 0
	for key in v.docs.keys() {
		if key.all_after('/').all_before('/') in reserved { continue }
		if key.starts_with('removed/') && key.all_after('/') !in v.config.workspaces {
			v.docs.delete('workspace/' + key.all_after('/'))
		} else if !key.starts_with('detached/') {
			continue
		}
		v.docs.delete(key)
		n++
		if n == 128 { break }
	}
	return n
}

fn (v &PeopleView) validate_detached(key string, row map[string]json2.Any) ! {
	at := str_field(row, 'at')
	session := str_field(row, 'session')
	opened := people_time(field(row, 'grantedAt'))!
	end := people_time(field(row, 'until'))!
	if row.len != 5 || !label(at) || v.known(at) || session == v.config.pi || !v.known(session)
		|| key != 'detached/' + at + '/agent/' + session || !contracts.workspace_elevation(opened, end)
		|| thing_key(field(row, 'by'), false)!.starts_with('system/') {
		return error(unavailable)
	}
}

fn (mut v PeopleView) detach_session(row map[string]json2.Any) ! {
	at := str_field(row, 'at')
	session := str_field(field(row, 'party').as_map(), 'session')
	if session == '' || v.elevation_phase(row)! != 2 { return }
	v.docs['detached/' + at + '/agent/' + session] = json2.Any({
		'at':        json2.Any(at)
		'session':   session
		'by':        field(row, 'by')
		'grantedAt': field(row, 'grantedAt')
		'until':     field(row, 'until')
	})
}
