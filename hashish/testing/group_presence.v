module testing

import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field }
import hashish.internal.roomroles

// Count distinct workspace steps consulted by role resolution. Reading
// grant rows or validating the Chord snapshot is separate work.
struct GroupLook {
	access  string
	parties []string
	steps   []string
	timed   bool
}

fn (v &PeopleView) group_projection(actor Actor) !PeopleRoles {
	if actor.kind != 'worker' { return v.projection(actor)! }
	if actor.id == v.config.pi || !v.live_place(actor.id) { return error(unavailable) }
	return v.project_party('agent/' + actor.id)!
}

fn (v &PeopleView) group_walk(at string, mut looked map[string]bool) ![]roomroles.Step {
	walk := v.walk(at)!
	for step in walk { looked[step.at] = true }
	return walk
}

// Two parties can share a site only along one line of descent. Start at
// the lower of their grant sites. A private boundary or a refusal is
// resolved by the usual walk, including the administrative pass.
fn (v &PeopleView) meeting(p PeopleRoles, target string, mut looked map[string]bool) !bool {
	mut callers := map[string]bool{}
	mut targets := map[string]bool{}
	for row in p.grants {
		if !v.live_place(row.at) { continue }
		if row.party == target { targets[row.at] = true }
		if row.party == p.own || row.party in p.groups { callers[row.at] = true }
	}
	if callers.len == 0 || targets.len == 0 { return false }
	mut sites := callers.clone()
	for at, _ in targets { sites[at] = true }
	for at in sorted_keys(sites.keys()) {
		mut ancestor := at
		mut under_caller := false
		mut under_target := false
		for {
			under_caller = under_caller || ancestor in callers
			under_target = under_target || ancestor in targets
			if ancestor == v.config.pi || (under_caller && under_target) { break }
			ancestor = v.config.parents[ancestor] or { v.config.pi }
		}
		if !contracts.watch_meeting(at in callers, at in targets, under_caller, under_target) {
			continue
		}
		walk := v.group_walk(at, mut looked)!
		if roomroles.decide(target, [], walk, p.grants)!.role != 'none'
			&& roomroles.decide(p.own, p.groups, walk, p.grants)!.role != 'none' {
			return true
		}
	}
	return false
}

fn (v &PeopleView) meets(p PeopleRoles, target string) !bool {
	mut looked := map[string]bool{}
	return v.meeting(p, target, mut looked)!
}

fn (v &PeopleView) inspect_group(actor Actor, id string) !GroupLook {
	group := 'group/' + id
	p := v.group_projection(actor)!
	mut parties := [p.own, group]
	parties << p.groups
	mut looked := map[string]bool{}
	if group !in v.docs { return GroupLook{ access: 'none', parties: parties } }
	manager := field(v.row(group)!, 'managedBy').as_map()
	kind := str_field(manager, 'kind')
	at := str_field(manager, 'workspace')
	if kind == 'workspace' && !v.live_place(at) {
		return GroupLook{ access: 'none', parties: parties }
	}
	mut admin := false
	if kind == 'workspace' {
		walk := v.group_walk(at, mut looked)!
		admin = roomroles.decide(p.own, p.groups, walk, p.grants)!.role == 'admin'
	}
	mut access := 'none'
	if actor.kind == 'worker' {
		if contracts.watch_worker(v.live_place(actor.id), kind == 'workspace', admin) {
			access = 'change'
		}
	} else {
		owner := v.owner_flag(actor.id)
		member := group in p.groups
		together := !owner && !member && !admin && v.meeting(p, group, mut looked)!
		access = roomroles.group_access(true, kind, owner, admin, member, together)
	}
	// Include expired elevations to handle a synthetic clock moving back.
	mut timed := false
	for key, doc in v.docs {
		if key.starts_with('elevation/') && thing_key(field(doc.as_map(), 'party'), true)! in parties {
			timed = true
			break
		}
	}
	return GroupLook{access, parties, looked.keys(), timed}
}

fn (v &PeopleView) access(actor Actor, id string) !string {
	return v.inspect_group(actor, id)!.access
}
