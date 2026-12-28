module engine

import hashish.internal.auth
import hashish.internal.broker
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, parse_json, registry_entries, sorted_keys, str_field, string_list, strings_any }
import hashish.internal.roomroster
import hashish.internal.storage
import json2
import time

const roster_refused = 'Approved direct product owner required for Radius management'
const roster_suspended = 'Radius group access suspended. Check the issuer and retry the organization sync.'

// An enrollment alone never adds a principal, assigns an agent or creates a
// session. Re-evaluate every group grant using only the issuing owner's static
// permissions, just like a named role invitation.
fn (h Harness) roster_scope(user string) !([]string, []string) {
	owners := string_list(h.registry, 'owners')
	if owners.len == 0 { return []string{}, []string{} }
	roles := registry_entries(h.registry, 'roles')
	mut selected := map[string]bool{}
	mut skills := map[string]bool{}
	for item in storage.roster_roles(h.root, h.broker.product_id, h.broker.pin, user)! {
		g := item.grant
		eligible := h.may_invite(g.owner, g.agent, user, g.role)
		if contracts.roster_access(contracts.roster_fresh(item.checked, time.now().unix_milli()),
			item.user == user, g.role in roles, eligible, user in owners) {
			selected[g.role] = true
			for name in string_list(roles, g.role) { skills[name] = true }
		}
	}
	return sorted_keys(selected.keys()), sorted_keys(skills.keys())
}

fn (h Harness) roster_controller(host Host, access UserAccess, same bool) bool {
	return contracts.roster_manage(host.user in string_list(h.registry, 'owners'),
		!access.workflow_only, 'roles' in h.registry && h.broker.pin == host.approval, same)
}

fn (h Harness) roster_recheck(host Host) ! {
	current := h.recheck_access(host)!
	if !current.roster_controller(host, current.grants(host.user,host.actor)!,
		current.broker.product_id == h.broker.product_id) { return error(roster_refused) }
}

fn (h Harness) roster_request(host Host, op Operation, access UserAccess) !json2.Any {
	identity := host.identify()!
	if !h.roster_controller(host, access, identity.principal()! == host.user) {
		return error(roster_refused)
	}
	org := str_field(op.request, 'organization')
	if !auth.valid_organization(org) { return error('Invalid Radius organization') }
	key := storage.RosterKey{
		product: h.broker.product_id
		pin:     h.broker.pin
		source:  digest(strings_any([identity.issuer, org]))
		owner:   host.user
	}
	if op.action == 'access.radius-sync' {
		return h.refresh_roster(host, key, identity, org, str_field(op.request, 'previous'))!
	}
	h.roster_recheck(host)!
	if op.action == 'access.radius-disconnect' {
		key.begin_refresh(h.root, '', true)!
		return {'active': json2.Any(false)}
	}
	if op.action == 'access.radius-show' {
		view := key.directory(h.root)!
		return {
			'active':    json2.Any(view.active)
			'checkedMs': view.checked
			'expiresMs': contracts.roster_deadline(view.checked)
			'people':    parse_json(json2.encode(view.people))!
			'groups':    parse_json(json2.encode(view.groups))!
			'grants':    parse_json(json2.encode(view.grants))!
		}
	}
	role := str_field(op.request, 'role')
	team := str_field(op.request, 'group')
	remove := op.action == 'access.radius-revoke'
	aliases := string_list(registry_entries(h.registry, 'roles'), role)
	static_skills := broker.role_skills(h.registry, host.user)
	mut held := aliases.len > 0
	for alias in aliases {
		if alias !in static_skills || !agent_allows(h.broker, [host.actor], alias) {
			held = false
			break
		}
	}
	changed := key.set_role(h.root, team, role, host.actor, remove,
		h.roster_controller(host, access, identity.principal()! == host.user), held)!
	return {'changed': json2.Any(changed)}
}

fn (h Harness) refresh_roster(host Host, key storage.RosterKey, identity auth.Identity,
	organization string, previous string) !json2.Any {
	ticket := key.begin_refresh(h.root, previous, false)!
	mut consumed := false
	defer {
		// Including transport exceptions and a change of principal mid-sync.
		// A newer refresh or disconnect has its own ticket and cannot be undone.
		if !consumed {
			key.finish_refresh(h.root, ticket, false, false, false, false, [], []) or {}
		}
	}
	roster := roomroster.refresh(identity, organization, key.source)
	h.roster_recheck(host)!
	stage := key.finish_refresh(h.root, ticket, identity.principal()! == host.user, roster.people_ok,
		roster.memberships_ok, roster.groups_ok, roster.people, roster.groups)!
	consumed = true
	return {
		'active':     json2.Any(stage == 2)
		'people':     roster.people.len
		'groups':     roster.groups.len
		'generation': ticket
	}
}

// The foreground watcher stays bound to the original owner and approval.
// Its generation is private to this CLI process. A manual disconnect or
// another sync invalidates its next pass, including across a restart.
fn manage_roster(root string, policy string, args []string) !json2.Any {
	host := harness_host(policy)
	watch := args[0] == 'radius-watch'
	action := if watch { 'access.radius-sync' } else { 'access.' + args[0] }
	request := {
		'organization': json2.Any(args[1])
		'group':        args[2] or { '' }
		'role':         args[3] or { '' }
	}
	if action != 'access.radius-sync' {
		return host.call(root, Operation{ action:action, request:request })!
	}
	owner := if watch { Host{...host, user:host.identify()!.principal()!} } else { host }
	mut previous := ''
	mut failures := 0
	for {
		mut query := request.clone()
		query['previous'] = previous
		answer := owner.call(root, Operation{ action:action, request:query })!
		mut result := answer.as_map().clone()
		previous = str_field(result, 'generation')
		result.delete('generation')
		active := field(result, 'active').bool()
		if !watch {
			if !active { return error(roster_suspended) }
			return result
		}
		if active { println(encode(result)) }
		if contracts.roster_report(!active, failures) { eprintln(roster_suspended) }
		if active { failures = 0 } else if failures < 2 { failures++ }
		time.sleep(contracts.roster_next(active) * time.millisecond)
	}
	return error(roster_suspended)
}
