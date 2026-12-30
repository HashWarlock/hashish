module testing

import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, str_field }
import hashish.internal.roomroles
import json2
import time

fn (c PeopleConfig) parent_digest() string {
	mut edges := map[string]json2.Any{}
	for child in c.workspaces { edges[child] = c.parents[child] or { c.pi } }
	return digest(json2.Any(edges))
}

fn (c PeopleConfig) clock() !i64 {
	// V 0.5.3 narrows the result of an if-expression with an
	// optional clock callback to int. Keep the accumulator i64.
	mut now := time.now().unix_milli()
	if read := c.now { now = read() }
	if !contracts.workspace_elevation(now, 0) { return error(unavailable) }
	return now
}

fn (v &PeopleView) below(at string, parent string) bool {
	mut id := at
	for depth := 0; depth <= 128; depth++ {
		if id == parent { return true }
		if id == v.config.pi { break }
		id = v.parent_of(id)
	}
	return false
}

fn (v &PeopleView) walk(at string) ![]roomroles.Step {
	if !v.live_place(at) { return error(unavailable) }
	mut steps := []roomroles.Step{}
	mut id := at
	for steps.len <= 128 {
		steps << roomroles.Step{id, 'private/' + id in v.docs}
		if id == v.config.pi { return steps }
		id = v.parent_of(id)
	}
	return error(unavailable)
}

fn (mut v PeopleView) set_private(args map[string]json2.Any) ! {
	at := str_field(args, 'workspace')
	is_private := field(args, 'private')
	if args.len != 2 || !v.live_place(at) || at == v.config.pi || is_private !is bool {
		return error(unavailable)
	}
	key := 'private/' + at
	if field(args, 'private') == json2.Any(true) {
		v.docs[key] = json2.Any({
			'workspace': json2.Any(at)
		})
	} else {
		if contracts.making_privacy(key in v.docs, v.outside_session(at)!, true) == 0 {
			return error('invalid/staysPrivate')
		}
		v.docs.delete(key)
	}
}

fn people_time(value json2.Any) !i64 {
	wire := encode(value)
	n := wire.i64()
	if n.str() != wire || n < 0 || n > 9007199254740991 { return error(unavailable) }
	return n
}

fn elevation_key(at string, key string) string {
	return 'elevation/' + at + '/' + key
}

fn (v &PeopleView) validate_elevation(key string, row map[string]json2.Any) ! {
	at := str_field(row, 'at')
	party := thing_key(field(row, 'party'), true)!
	granted_at := people_time(field(row, 'grantedAt'))!
	until := people_time(field(row, 'until'))!
	request := field(row, 'request')
	origin := thing_key(field(row, 'by'), false)!
	if row.len != 6 || !v.known(at) || !v.permitted_party(at, party)
		|| (party.starts_with('agent/') && (!v.known(party.all_after('/')) || party.all_after('/') == v.config.pi))
		|| key != elevation_key(at, party) || !contracts.workspace_elevation(granted_at, until)
		|| request !is string || (request.str() != '' && !label(request.str()))
		|| origin.starts_with('system/') {
		return error(unavailable)
	}
}

// Grants overlay an ordinary role. Taking one back never deletes the
// underlying role. A deadline of zero lasts until explicit withdrawal.
fn (mut v PeopleView) elevation(method string, args map[string]json2.Any, actor Actor) ! {
	at := str_field(args, 'workspace')
	party := field(args, 'party')
	id := thing_key(party, true)!
	agent := id.starts_with('agent/')
	session := id.all_after('/')
	live := v.live_place(session) && session != v.config.pi
	key := elevation_key(at, id)
	if method == 'takeBack' {
		if args.len != 2 || !v.live_place(at) { return error(unavailable) }
		if actor.kind != 'server' {
			check := Withdrawal{actor, at}
			if !v.may_withdraw(check)! { return error(unavailable) }
			v.withdrawal = check
		}
		if agent && !live { return }
		if agent && key in v.docs { v.tell_end(v.row(key)!, actor, false, false, false)! }
		v.docs.delete(key)
		return
	}
	if actor.kind != 'server' || args.len != 4 + int('request' in args) {
		return error(unavailable)
	}
	v.deadline = people_time(field(args, 'until'))!
	protected := at == v.config.pi && id.starts_with('person/') && v.owner_flag(session)
	if !contracts.session_grant(v.live_place(at), v.permitted_party(at, id), protected, agent, live, v.now, v.deadline) {
		return error(unavailable)
	}
	if agent { v.close_session(session, at)! }
	request := args['request'] or { json2.Any('') }
	v.docs[key] = json2.Any({
		'at':        json2.Any(at)
		'party':     party
		'by':        field(args, 'by')
		'grantedAt': v.now
		'until':     v.deadline
		'request':   request
	})
}

fn (v &PeopleView) active_until(row map[string]json2.Any) !i64 {
	if v.elevation_phase(row)! != 2 { return -1 }
	return people_time(field(row, 'until'))!
}

// Build a projection from one Chord revision. A provider and a manual
// membership in the same group contribute only one party.
struct PeopleRoles {
	own    string
	groups []string
	grants []roomroles.Grant
}

fn (v &PeopleView) projection(actor Actor) !PeopleRoles {
	if actor.kind != 'person' || actor.sign_in == '' { return error(unavailable) }
	return v.roles_for(actor.id)!
}

fn (v &PeopleView) roles_for(person string) !PeopleRoles {
	own := 'person/' + person
	if own !in v.docs { return error(unavailable) }
	return v.project_party(own)!
}

fn (v &PeopleView) project_party(own string) !PeopleRoles {
	mut groups := map[string]bool{}
	mut grants := []roomroles.Grant{}
	for key, value in v.docs {
		if key.starts_with('member/') {
			row := value.as_map()
			if own == 'person/' + str_field(row, 'person') {
				groups['group/' + str_field(row, 'group')] = true
			}
			continue
		}
		overlay := key.starts_with('elevation/')
		if !overlay && !key.starts_with('role/') { continue }
		row := value.as_map()
		at := str_field(row, 'at')
		if !v.live_place(at) && !v.live_place(v.item_home(at)) { continue }
		party := thing_key(field(row, 'party'), true)!
		if party.starts_with('agent/') && v.known(party.all_after('/')) && !v.live_place(party.all_after('/')) {
			continue
		}
		if overlay && role_key(at, party) in v.docs { continue }
		mut elevated := false
		if doc := v.docs[elevation_key(at, party)] {
			elevated = v.active_until(doc.as_map())! >= 0
		}
		if overlay && !elevated { continue }
		rank := if overlay { 'none' } else { str_field(row, 'role') }
		grants << roomroles.Grant{ at: at, party: party, role: rank, elevated: elevated }
	}
	mut keys := groups.keys()
	keys.sort()
	return PeopleRoles{own, keys, grants}
}
