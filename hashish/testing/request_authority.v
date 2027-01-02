module testing

import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.roomroles
import json2

struct RequestIntent {
	actor       Actor
	action      int
	at          string
	id          string
	expires     i64
	named       bool
	members     []string
	make_target map[string]json2.Any
	editor_only bool
}

fn (v &PeopleView) question_rank(person string, at string) !int {
	if !v.live_place(at) || 'person/' + person !in v.docs { return 0 }
	p := v.roles_for(person)!
	return roomroles.ranks.index(roomroles.decide(p.own, p.groups, v.walk(at)!, p.grants)!.role)
}

fn (v &PeopleView) question_recipient(person string, path []roomroles.Step, named bool, elevation bool, target map[string]json2.Any, editor_only bool) !int {
	if 'person/' + person !in v.docs { return 0 }
	p := v.roles_for(person)!
	level := roomroles.decide(p.own, p.groups, path, p.grants)!.role
	rank := roomroles.ranks.index(level)
	owner := v.owner_flag(person)
	mut ordinary := 0
	mut has_row := false
	if owner {
		// Only automatic owner grants are excluded. Admin elevations,
		// direct roles and group grants on the path remain candidates.
		mut rows := []roomroles.Grant{}
		places := path.map(it.at)
		for grant in p.grants {
			if grant.at !in places || (grant.party != p.own && grant.party !in p.groups) {
				continue
			}
			if grant.at == v.config.pi && grant.party == p.own && !grant.elevated {
				source := field(v.row(role_key(grant.at, p.own))!, 'source')
				if thing_key(source, false)! == 'system/owner' { continue }
			}
			has_row = true
			rows << grant
		}
		ordinary = roomroles.ranks.index(roomroles.decide(p.own, p.groups, path, rows)!.role)
	}
	if target.len > 0 {
		if !v.make_permits(target, rank) { return 0 }
		if owner && ((named && !has_row) || (!named && !v.make_permits(target, ordinary))) {
			return 2
		}
		return 1
	}
	if editor_only {
		return contracts.request_recipient(contracts.mcp_request_rank(rank), owner, named,
			has_row, contracts.mcp_request_rank(ordinary))
	}
	if elevation { return contracts.elevation_recipient(rank, owner, ordinary) }
	return contracts.request_recipient(rank, owner, named, has_row, ordinary)
}

fn (v &PeopleView) request_audience(at string, named bool, ids []string, elevation bool) ![]string {
	return v.target_audience(at, named, ids, elevation, map[string]json2.Any{}, false)!
}

fn (v &PeopleView) target_audience(at string, named bool, ids []string, elevation bool, target map[string]json2.Any, editor_only bool) ![]string {
	path := v.walk(at)!
	mut candidates := map[string]bool{}
	if named {
		for id in ids { candidates[id] = true }
	} else {
		for key in v.docs.keys() {
			if key.starts_with('person/') { candidates[key.all_after('/')] = true }
		}
	}
	mut ordinary := []string{}
	mut fallback := []string{}
	for id, _ in candidates {
		match v.question_recipient(id, path, named, elevation, target, editor_only)! {
			1 { ordinary << id }
			2 { fallback << id }
			else {
				if named { return error('invalid/requestRecipients') }
			}
		}
	}
	if ordinary.len > 0 && fallback.len > 0 && named { return error('invalid/requestRecipients') }
	if ordinary.len == 0 { ordinary = fallback.clone() }
	if ordinary.len == 0 { return error('invalid/requestNobody') }
	ordinary.sort()
	return ordinary
}

fn question_asker(row map[string]json2.Any, person string) bool {
	return person != '' && field(row, 'by') == directory_party(person)
}

fn question_members(row map[string]json2.Any) []string {
	return field(row, 'members').as_array().map(it.str())
}

// Recompute the pre-write authority under the Chord writer. An elevation
// can expire without any intervening change to the document revision.
fn (d &PeopleDirectory) question_boundary(q RequestIntent, v &PeopleView, opened i64) ! {
	server := q.actor.kind == 'server'
	person := d.host.signed_person(q.actor)
	rank := if person { v.question_rank(q.actor.id, q.at)! } else { 0 }
	mut open := true
	mut addressed := false
	mut asker := false
	mut same := true
	if q.action <= 2 {
		same = v.target_audience(q.at, q.named, q.members, false, q.make_target, q.editor_only)! == q.members
	} else {
		row := v.row('request/' + q.id)!
		open = field(row, 'outcome') == json2.Any(json2.null)
		addressed = q.actor.id in question_members(row)
		if str_field(row, 'type') == mcp_sign_in_type && contracts.mcp_request_rank(rank) == 0 {
			addressed = false
		}
		asker = question_asker(row, q.actor.id)
		same = str_field(row, 'workspace') == q.at && people_time(field(row, 'expiresAt'))! == q.expires
	}
	mut allowed := contracts.request_authority(q.action, person, server, rank, addressed, asker)
	if q.actor.kind == 'worker' {
		allowed = d.host.signed_worker(q.actor) && match q.action {
			1 { v.worker_can_ask(q.actor, q.at)! }
			4 { worker_access(v.row('request/' + q.id)!, q.actor.id, true) }
			else { false }
		}
	}
	if !contracts.request_commit(opened, v.now, q.expires, open, allowed, same) {
		return error('forbidden/notGiven')
	}
}
