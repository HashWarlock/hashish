module testing

import context
import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field }
import json2

// Holding an identity never holds its owner flag. Every access and
// restricted query checks the original sign-in and current directory.
@[noinit]
pub struct OwnerAccess {
	d     &PeopleDirectory
	actor Actor
}

pub fn (t TestThings) owner_access(header string) !OwnerAccess {
	actor := t.group_identity(header)!
	d := t.service.directory or { return error(unavailable) }
	return OwnerAccess{d, actor}
}

fn (v &PeopleView) owner_right(actor Actor) bool {
	return contracts.detail_allowed(true, actor.kind == 'person' && v.owner_flag(actor.id), false)
}

pub fn (a OwnerAccess) read(ctx context.Context) !bool {
	d := a.d
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.observer_view(ctx)!
	owner := v.owner_right(a.actor)
	if !d.host.signed_action(a.actor, 'scopeAccess') || thing_cancelled(ctx) {
		return error(unavailable)
	}
	return owner
}

// A role at or below a branch is an assignment, not an effective grant
// at the branch root. An unplaced membership and a None row add nobody.
// An owner reaches every live branch. Never expose this roster to a caller
// who has only workspace Admin or whose grant was withdrawn.
pub fn (a OwnerAccess) role_persons(workspace string, ctx context.Context) ![]string {
	d := a.d
	d.gate.lock()
	defer { d.gate.unlock() }
	v := d.observer_view(ctx)!
	if !v.owner_right(a.actor) || !d.host.signed_action(a.actor, 'scopeAccess') {
		return error(unavailable)
	}
	at := if workspace == '' { v.config.pi } else { workspace }
	if !v.live_place(at) { return error(unavailable) }
	mut assigned := map[string]bool{}
	mut people := map[string]bool{}
	for key, doc in v.docs {
		if key.starts_with('person/') {
			if field(doc.as_map(), 'owner') == json2.Any(true) { people[key.all_after('/')] = true }
			continue
		}
		if !key.starts_with('role/') { continue }
		row := doc.as_map()
		if str_field(row, 'role') !in directory_rungs { continue }
		site := str_field(row, 'at')
		place := if v.known(site) { site } else { v.item_home(site) }
		if !v.live_place(place) || !v.below(place, at) || v.walk(place)!.any(!v.live_place(it.at)) {
			continue
		}
		party := thing_key(field(row, 'party'), true)!
		if party.starts_with('person/') && party in v.docs {
			people[party.all_after('/')] = true
		} else if party.starts_with('group/') && party in v.docs {
			assigned[party] = true
		}
	}
	for key, doc in v.docs {
		if !key.starts_with('member/') { continue }
		row := doc.as_map()
		person := str_field(row, 'person')
		if 'group/' + str_field(row, 'group') in assigned && 'person/' + person in v.docs {
			people[person] = true
		}
	}
	out := sorted_keys(people.keys())
	if !d.host.signed_action(a.actor, 'scopeAccess') || thing_cancelled(ctx) {
		return error(unavailable)
	}
	return out
}
