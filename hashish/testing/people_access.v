module testing

import context
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomroles
import json2

pub type WorkspaceRole = roomroles.Answer

// Never accept a caller, owner bit, clock or list of groups from a page.
fn (t TestThings) people_call(header string, method string, args string, ctx context.Context) !string {
	mut s := t.instance
	s.enter()!
	defer { s.work.done() }
	if !s.plan.plugins.any(it.name == 'pi.things' && it.people != none) || thing_cancelled(ctx) {
		return error(unavailable)
	}
	host := Host{ instance: s }
	actor := host.authenticate(header) or { return error(unavailable) }
	if actor.kind != 'person' { return error(unavailable) }
	action := t.service.share or { return error(unavailable) }
	reply := action(actor, ThingRequest{ method: method, args: args }, ctx)!
	if !s.live() || thing_cancelled(ctx) { return error(unavailable) }
	return reply
}

pub fn (t TestThings) role_at(header string, workspace string, ctx context.Context) !WorkspaceRole {
	args := encode({
		'workspace': json2.Any(workspace)
	})
	raw := t.people_call(header, 'resolveRole', args, ctx)!
	return WorkspaceRole(json2.decode[roomroles.Answer](raw, strict: true)!)
}

pub fn (t TestThings) group_access(header string, group string, ctx context.Context) !string {
	args := encode({
		'group': json2.Any(group)
	})
	raw := t.people_call(header, 'groupAccess', args, ctx)!
	return json2.decode[string](raw, strict: true)!
}

pub fn (t TestThings) rename_group(header string, group string, name string, ctx context.Context) ! {
	args := encode({
		'group': json2.Any(group)
		'name':  name
	})
	if t.people_call(header, 'renameGroup', args, ctx)! != 'null' { return error(unavailable) }
}

fn (v &PeopleView) policy_read(actor Actor, method string, args map[string]json2.Any) !string {
	if args.len != 1 { return error(unavailable) }
	if method == 'groupAccess' {
		access, _ := v.access(actor, str_field(args, 'group'))!
		return encode(json2.Any(access))
	}
	walk := v.walk(str_field(args, 'workspace'))!
	p := v.projection(actor)!
	return json2.encode(roomroles.decide(p.own, p.groups, walk, p.grants)!)
}

// With a fixed workspace tree, presence can begin only where one of
// the parties has a row. Test that both are present at the same site.
fn (v &PeopleView) meets(p PeopleRoles, target string) !bool {
	mut candidates := map[string]bool{}
	for row in p.grants {
		if row.party == target || row.party == p.own || row.party in p.groups {
			candidates[row.at] = true
		}
	}
	for at, _ in candidates {
		walk := v.walk(at)!
		if roomroles.decide(target, [], walk, p.grants)!.role != 'none'
			&& roomroles.decide(p.own, p.groups, walk, p.grants)!.role != 'none' {
			return true
		}
	}
	return false
}

// Only a temporary grant that actually determined the manager's Admin
// role can impose a commit deadline. Unrelated expirations do not.
fn (v &PeopleView) access(actor Actor, id string) !(string, i64) {
	p := v.projection(actor)!
	group := 'group/' + id
	if group !in v.docs { return 'none', i64(0) }
	manager := field(v.row(group)!, 'managedBy').as_map()
	kind := str_field(manager, 'kind')
	owner := v.owner_flag(actor.id)
	member := group in p.groups
	mut admin := false
	mut deadline := i64(0)
	if kind == 'workspace' {
		walk := v.walk(str_field(manager, 'workspace'))!
		answer := roomroles.decide(p.own, p.groups, walk, p.grants)!
		admin = answer.role == 'admin'
		if admin {
			if grant := v.docs[elevation_key(answer.at, answer.party)] {
				role := v.docs[role_key(answer.at, answer.party)] or { json2.Any(map[string]json2.Any{}) }
				if str_field(role.as_map(), 'role') != 'admin' {
					deadline = v.active_until(grant.as_map())!
					if deadline < 0 { return error(unavailable) }
				}
			}
		}
	}
	together := !owner && !member && !admin && v.meets(p, group)!
	return roomroles.group_access(true, kind, owner, admin, member, together), deadline
}
