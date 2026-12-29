module testing

import context
import hashish.internal.contracts
import hashish.internal.model { encode, field, sorted_keys, str_field }
import hashish.internal.roomroles
import json2

struct Withdrawal {
	actor Actor
	at    string
}

fn (v &PeopleView) may_withdraw(w Withdrawal) !bool {
	if !v.live_place(w.at) { return false }
	return v.workspace_admin(v.group_projection(w.actor)!, w.at)!
}

// Never accept a caller or proof of Share supplied in the request.
pub fn (t TestThings) take_back(header string, workspace string, party string, ctx context.Context) ! {
	actor := t.group_identity(header)!
	result := t.people_as(actor, 'takeBack', encode({
		'workspace': json2.Any(workspace)
		'party':     thing_json(party)!
	}), ctx)!
	if result != 'null' { return error(unavailable) }
}

fn (v &PeopleView) elevation_phase(row map[string]json2.Any) !int {
	party := field(row, 'party').as_map()
	available := str_field(party, 'kind') != 'agent' || v.live_place(str_field(party, 'session'))
	return contracts.session_phase(people_time(field(row, 'grantedAt'))!, people_time(field(row, 'until'))!,
		v.now, v.live_place(str_field(row, 'at')), available)
}

fn (v &PeopleView) outside_grant(key string, row map[string]json2.Any, session string) !bool {
	if !key.starts_with('role/') && !key.starts_with('elevation/') { return false }
	if str_field(field(row, 'party').as_map(), 'session') != session { return false }
	target := str_field(row, 'at')
	at := if v.known(target) { target } else { v.item_home(target) }
	elevated := key.starts_with('elevation/')
	// An unexpired row with a future start after clock rollback can
	// become active again. Keep the session private across that gap.
	temporary := elevated && v.elevation_phase(row)! != 0
	return contracts.session_private(at != session, v.live_place(at) && v.live_place(session),
		!elevated && str_field(row, 'role') != 'none', temporary)
}

fn (v &PeopleView) outside_session(session string) !bool {
	for key, doc in v.docs {
		if v.outside_grant(key, doc.as_map(), session)! { return true }
	}
	return false
}

// Restoring either endpoint can reactivate an outside row. Sweep first
// so an expired grant cannot make the session private again.
fn (mut v PeopleView) restore_sessions() ! {
	v.sweep_elevations()!
	mut close := map[string]bool{}
	for key, doc in v.docs {
		row := doc.as_map()
		session := str_field(field(row, 'party').as_map(), 'session')
		if session != '' && v.outside_grant(key, row, session)! { close[session] = true }
	}
	for session, _ in close {
		v.set_private({
			'workspace': json2.Any(session)
			'private':   true
		})!
	}
}

pub struct SessionGrant {
pub:
	at        string
	place     string
	by        string
	until     i64
	take_back bool
}

pub fn (t TestThings) session_grants(header string, session string, ctx context.Context) ![]SessionGrant {
	raw := t.people_as(t.group_identity(header)!, 'sessionGrants', encode({
		'session': json2.Any(session)
	}), ctx)!
	return json2.decode[[]SessionGrant](raw, strict: true)!
}

fn (v &PeopleView) session_grants(actor Actor, session string) ![]SessionGrant {
	return v.session_rows(v.group_projection(actor)!, session)!
}

fn (v &PeopleView) session_rows(p PeopleRoles, session string) ![]SessionGrant {
	if !v.live_place(session) || session == v.config.pi { return error(unavailable) }
	reader := roomroles.decide(p.own, p.groups, v.walk(session)!, p.grants)!.role != 'none'
	if !reader { return error(unavailable) }
	mut results := []SessionGrant{}
	for key in sorted_keys(v.docs.keys()) {
		detached := key.starts_with('detached/')
		if (!detached && !key.starts_with('elevation/')) || !key.ends_with('/agent/' + session) {
			continue
		}
		row := v.row(key)!
		if detached {
			if contracts.session_phase(people_time(field(row, 'grantedAt'))!, people_time(field(row, 'until'))!, v.now, true, true) != 2 {
				continue
			}
		} else if v.elevation_phase(row)! != 2 {
			continue
		}
		at := str_field(row, 'at')
		role := if detached {
			'none'
		} else {
			roomroles.decide(p.own, p.groups, v.walk(at)!, p.grants)!.role
		}
		action := contracts.session_dock(reader, true, role != 'none', role == 'admin')
		if action == 0 { continue }
		giver := str_field(field(row, 'by').as_map(), 'person')
		name := if 'person/' + giver in v.docs {
			str_field(v.row('person/' + giver)!, 'name')
		} else {
			''
		}
		results << SessionGrant{at, if action >= 2 { v.workspace_name(at) } else { '' }, name, people_time(field(row, 'until'))!, action == 3}
	}
	results.sort(a.at < b.at)
	return results
}

pub struct ScopeAccess {
pub:
	present bool
	role    string
}

// Membership in a descendant gives a route through an ancestor. It
// never makes the caller present at the ancestor.
pub fn (t TestThings) scope_access(header string, at string, ctx context.Context) !ScopeAccess {
	raw := t.people_as(t.group_identity(header)!, 'scopeAccess', encode({
		'workspace': json2.Any(at)
	}), ctx)!
	return json2.decode[ScopeAccess](raw, strict: true)!
}

fn (v &PeopleView) scope_access(actor Actor, at string) !ScopeAccess {
	p := v.group_projection(actor)!
	role := roomroles.decide(p.own, p.groups, v.walk(at)!, p.grants)!.role
	mut path := false
	if role == 'none' {
		for g in p.grants {
			if (g.party != p.own && g.party !in p.groups) || !v.live_place(g.at) || !v.below(g.at, at) {
				continue
			}
			if roomroles.decide(p.own, p.groups, v.walk(g.at)!, p.grants)!.role != 'none' {
				path = true
				break
			}
		}
	}
	access := contracts.session_visibility(v.live_place(at), role != 'none', path)
	if access == 0 { return error(unavailable) }
	return ScopeAccess{access == 2, role}
}
