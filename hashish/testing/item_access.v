module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomroles
import json2

// Resolve the signed person's role without accepting a party, a home
// workspace, a list of ancestors, or a role from the caller.
pub fn (t TestThings) role_on(header string, workspace string, thing string, ctx context.Context) !WorkspaceRole {
	raw := t.people_call(header, 'itemRole', encode({
		'workspace': json2.Any(workspace)
		'thing':     thing
	}), ctx)!
	return WorkspaceRole(json2.decode[roomroles.Answer](raw, strict: true)!)
}

fn (v &PeopleView) item_home(id string) string {
	item := v.docs['thing/' + id] or { return '' }
	return str_field(item.as_map(), 'workspace')
}

fn (v &PeopleView) on_item(p PeopleRoles, at string, id string) !roomroles.Answer {
	if !v.available_item(at, id) { return error(unavailable) }
	return roomroles.decide_item(p.own, p.groups, v.walk(at)!, p.grants, id, v.item_home(id))!
}

fn (v &PeopleView) share_item(p PeopleRoles, at string, target string) !bool {
	if !v.live_place(at) || (target != '' && !v.available_item(at, target)) { return false }
	rank := if target == '' { 0 } else { roomroles.ranks.index(v.on_item(p, at, target)!.role) }
	return contracts.item_share(true, false, v.workspace_admin(p, at)!, target != '', rank)
}

fn (mut v PeopleView) validate_item(key string, row map[string]json2.Any) ! {
	id := str_field(row, 'thing')
	maker := thing_key(field(row, 'by'), false)!
	people_time(field(row, 'madeAt'))!
	if 'view' in row { validate_item_view(field(row, 'view'))! }
	requested := 'makeRequest' in row
	if requested && (!directory_id(str_field(row, 'makeRequest')) || !maker.starts_with('person/')
		|| !make_kind_name(str_field(row, 'kind'))) {
		return error(unavailable)
	}
	guard := str_field(row, 'kind') == 'test.guard'
	if guard != ('placeAtLeast' in row) || (guard && str_field(row, 'placeAtLeast') != 'admin') {
		return error(unavailable)
	}
	registered := 'retire' in row
	if !contracts.keyed_identity(directory_id(id), derived_thing(id), registered && derived_thing(id), maker.starts_with('plugin/'), requested)
		|| (registered && (requested || (!maker.starts_with('plugin/') && !maker.starts_with('person/')) || field(row, 'retire') !is bool || !make_kind_name(str_field(row, 'kind')))) {
		return error(unavailable)
	}
	v.check_item_rules(row, maker)!
	if 'single' in row && ((!registered && !requested) || field(row, 'single') != json2.Any(true)) {
		return error(unavailable)
	}
	if 'runs' in row {
		if !registered && !requested { return error(unavailable) }
		run_url(str_field(row, 'runs'))!
	}
	if row.len != 6 + int('view' in row) + int(guard) + int(requested) + int(registered) + int('fixed' in row) + int('belowOnly' in row) + int('single' in row) + int('runs' in row) || key != 'thing/' + id || id in v.config.workspaces
		|| id == v.config.pi || 'group/' + id in v.docs || 'person/' + id in v.docs || 'invite/' + id in v.docs
		|| !v.known(str_field(row, 'workspace')) || !directory_name(str_field(row, 'name'))
		|| (!requested && !registered && !(v.config.making_rules && str_field(row, 'kind') in making_items) && !(v.config.radius && str_field(row, 'kind') == radius_account) && str_field(row, 'kind') !in [
			session_agent_kind,
			'test.board',
			'test.noted',
			'test.one-waiting',
			'test.guard',
			'test.renamer',
			'test.defaults',
			'test.seeded',
			'test.login',
			'test.guide',
			'test.tools',
			'test.kit',
			'test.sealed',
		])
		|| (!maker.starts_with('plugin/') && !maker.starts_with('thing/') && !maker.starts_with('person/') && !maker.starts_with('agent/')) {
		return error(unavailable)
	}
	if directory_id(id) && id > v.last { v.last = id }
}

// The fixture board and noted kinds take an empty object as input.
// A person's maker row is independent of the lifetime of the board.
fn (mut v PeopleView) make_item(args map[string]json2.Any) !json2.Any {
	at := str_field(args, 'workspace')
	by := field(args, 'by')
	party := thing_key(by, false)!
	if v.boards_absent && str_field(args, 'kind') in ['test.board', 'test.guard'] {
		return error(unavailable)
	}
	if args.len != 5 || !v.live_place(at) || field(args, 'input') != json2.Any(map[string]json2.Any{})
		|| (party.starts_with('agent/') && (!v.live_place(party.all_after('/')) || v.row_kind(party.all_after('/')) != 'test.session'))
		|| (party.starts_with('person/') && party !in v.docs) {
		return error(unavailable)
	}
	id := v.new_id()!
	mut made := {
		'thing':     json2.Any(id)
		'workspace': at
		'kind':      field(args, 'kind')
		'name':      field(args, 'name')
		'by':        by
		'madeAt':    v.now
	}
	if str_field(args, 'kind') == 'test.guard' { made['placeAtLeast'] = 'admin' }
	v.docs['thing/' + id] = json2.Any(made)
	if str_field(args, 'kind') == 'test.seeded' {
		v.docs['made/' + id] = json2.Any({
			'thing':     json2.Any(id)
			'workspace': at
			'attempts':  0
		})
	}
	if party.starts_with('person/') {
		v.system_grant(id, party, by, 'admin', 'maker')
	}
	return json2.Any(id)
}

fn (mut v PeopleView) erase_item(id string) ! {
	for key in v.docs.keys() {
		if (key.starts_with('seed/') && str_field(v.row(key)!, 'thing') == id) || key.starts_with('role/' + id + '/') || (key.starts_with('switch/') && key.ends_with('/' + id))
			|| (key.starts_with('invite/')
				&& str_field(v.row(key)!, 'target') == id) {
			v.docs.delete(key)
		}
	}
	v.docs.delete('made/' + id)
	v.remove_row_settings(id)
	v.detach_worker(id)!
	v.retire_registered(id)!
	v.docs.delete('thing/' + id)
	v.delete_source({
		'source': json2.Any({
			'kind':  json2.Any('thing')
			'thing': id
		})
	}, Actor{ kind: 'server' })!
}

fn (mut v PeopleView) item_operation(method string, args map[string]json2.Any) !json2.Any {
	match method {
		'make' { return v.make_item(args)! }
		'makeWorkspace' { return v.make_workspace(args)! }
		'moveWorkspace', 'moveReport' { return v.move_workspace(args, method == 'moveReport')! }
		'renameWorkspace' { v.rename_workspace(args)! }
		'setArchived' { return v.set_archived(args)! }
		'removeWorkspace', 'cutWorkspace' { v.remove_branch(args, method == 'cutWorkspace')! }
		'sweepCuts' {
			if args.len != 0 { return error(unavailable) }
			return json2.Any(v.sweep_cuts())
		}
		'rename', 'move' { v.item_edit(method, args)! }
		'setSwitch', 'setDefaults' { v.item_switch(method, args)! }
		'remove' {
			at := str_field(args, 'workspace')
			id := str_field(args, 'thing')
			if args.len != 2 || !v.live_place(at) || v.item_home(id) != at {
				return error(unavailable)
			}
			v.check_removal(id)!
			v.erase_item(id)!
		}
		else { return error(unavailable) }
	}
	return json2.Any(json2.null)
}
