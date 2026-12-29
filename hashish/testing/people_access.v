module testing

import context
import hashish.internal.model { encode, field, str_field }
import hashish.internal.roomroles
import json2

pub type WorkspaceRole = roomroles.Answer

// Never accept a caller, owner bit, clock or list of groups from a page.
fn (t TestThings) people_call(header string, method string, args string, ctx context.Context) !string {
	actor := t.people_identity(header)!
	return t.people_as(actor, method, args, ctx)!
}

fn (t TestThings) people_identity(header string) !Actor {
	host := Host{ instance: t.instance }
	actor := host.authenticate(header) or { return error(unavailable) }
	if actor.kind != 'person' || actor.sign_in == '' { return error(unavailable) }
	return actor
}

// A group handle retains only its session identity, never the bearer.
fn (s &Instance) signed_person(actor Actor) bool {
	if actor.kind != 'person' || actor.sign_in == '' { return false }
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.active { return false }
	for _, issued in s.issued {
		if issued == actor { return true }
	}
	return false
}

fn (t TestThings) people_as(actor Actor, method string, args string, ctx context.Context) !string {
	mut s := t.instance
	s.enter()!
	defer { s.work.done() }
	if !s.plan.plugins.any(it.name == 'pi.things' && it.people != none) || thing_cancelled(ctx)
		|| !s.signed_action(actor, method) {
		return error(unavailable)
	}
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
		access := v.access(actor, str_field(args, 'group'))!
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
		if !v.live_place(row.at) { continue }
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

fn (v &PeopleView) access(actor Actor, id string) !string {
	p := v.projection(actor)!
	group := 'group/' + id
	if group !in v.docs { return 'none' }
	manager := field(v.row(group)!, 'managedBy').as_map()
	kind := str_field(manager, 'kind')
	owner := v.owner_flag(actor.id)
	member := group in p.groups
	if kind == 'workspace' && !v.live_place(str_field(manager, 'workspace')) { return 'none' }
	admin := kind == 'workspace' && v.workspace_admin(p, str_field(manager, 'workspace'))!
	together := !owner && !member && !admin && v.meets(p, group)!
	return roomroles.group_access(true, kind, owner, admin, member, together)
}

fn (v &PeopleView) workspace_admin(p PeopleRoles, at string) !bool {
	if !v.live_place(at) { return false }
	walk := v.walk(at)!
	return roomroles.decide(p.own, p.groups, walk, p.grants)!.role == 'admin'
}
