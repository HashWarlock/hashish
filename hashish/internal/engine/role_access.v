module engine

import hashish.internal.broker
import hashish.internal.contracts
import hashish.internal.model { field, registry_entries, sorted_keys, str_field, string_list, strings_any, valid_principal }
import hashish.internal.storage
import json2

// Every entry into an approved product gets a fresh principal view, including
// calls from a running map, MCP session, supervisor or context recheck.
fn (h Harness) for_principal(user string) !Harness {
	if 'roles' !in h.registry { return h }
	if user !in registry_entries(h.registry, 'principals') {
		return error('An approved role binding is required')
	}
	mut names := broker.role_skills(h.registry, user)
	if string_list(h.registry, 'owners').len > 0 {
		names << storage.owner_grants(h.root, h.broker.product_id, h.broker.pin, user)!
	}
	return Harness{ ...h, broker: h.broker.restrict(names) }
}

// Owner operations are signed-in CLI commands. No owner identifier, claimed
// role, policy digest or permission flag can be supplied by a tool call.
pub fn manage_access(root string, policy string, args []string) !json2.Any {
	command := args[0] or { '' }
	if !contracts.access_command(command, args.len) { return error('Invalid access command') }
	user := args[1] or { '' }
	if args.len > 1 && !valid_principal(user) {
		return error('Expected a principal digest from whoami')
	}
	return harness_host(policy).call(root, Operation{
		action:  'access.' + command
		request: {
			'user':  json2.Any(user)
			'skill': args[2] or { '' }
		}
	})!
}

fn agent_allows(b broker.Broker, agents []string, name string) bool {
	for agent in agents {
		if _ := b.authorize(agent, name) { return true }
	}
	return false
}

fn (h Harness) access_request(host Host, op Operation, access UserAccess) !json2.Any {
	if 'roles' !in h.registry { return error('Role-based access is not enabled for this product') }
	requested := str_field(op.request, 'user')
	user := if requested == '' { host.user } else { requested }
	owners := string_list(h.registry, 'owners')
	allowed, owner := contracts.access_target(valid_principal(user), user == host.user,
		host.user in owners, access.workflow_only)
	if !allowed {
		return error('Product owner access required')
	}
	binding := registry_entries(h.registry, 'principals')[user] or { return error('Unknown product principal') }
	agents := string_list(binding.as_map(), 'agents')
	only := field(binding.as_map(), 'workflowOnly').bool()
	mut baseline := broker.role_skills(h.registry, user)
	b := h.broker
	if op.action == 'access.show' {
		grants := if owners.len > 0 {
			storage.owner_grants(h.root, b.product_id, b.pin, user)!
		} else {
			[]string{}
		}
		baseline << grants
		scoped := b.restrict(baseline)
		actors := if user == host.user { [host.actor] } else { agents }
		mut skills := []string{}
		if !only {
			for name in sorted_keys(b.skills.keys()) {
				if agent_allows(scoped, actors, name) { skills << name }
			}
		}
		return {
			'user':   json2.Any(user)
			'owner':  user in owners
			'roles':  strings_any(sorted_keys(string_list(binding.as_map(), 'roles')))
			'grants': strings_any(sorted_keys(grants))
			'skills': strings_any(skills)
		}
	}
	name := str_field(op.request, 'skill')
	// Check the owner's static role separately. An exception received
	// from another owner cannot authorize a further grant.
	adding := op.action == 'access.grant'
	valid, grant, revoke := contracts.owner_change(op.action, owner, user != host.user, !only,
		name in b.skills, adding && name in broker.role_skills(h.registry, host.user),
		adding && agent_allows(b, [host.actor], name), adding && agent_allows(b, agents, name),
		name in baseline)
	if !valid {
		return error('Access change denied')
	}
	if !grant && !revoke {
		return error('Skill outside the approved owner or recipient scope')
	}
	if host.identify()!.principal()! != host.user { return error('Account changed') }
	current := approved_harness(h.root, host.path, host.actor, host.approval, false)!
	current.grants(host.user, host.actor)!
	if !contracts.rbac_recheck(b.pin == current.broker.pin, current.broker.denied == b.denied,
		current.broker.product_id == b.product_id) {
		return error('Product approval changed')
	}
	changed := storage.set_owner_grant(h.root, b.product_id, b.pin, user, name, host.user, grant)!
	return {
		'user':    json2.Any(user)
		'skill':   name
		'action':  op.action.all_after('.')
		'changed': changed
	}
}

// A delegated workflow can run across several independent calls. A change to
// the initiating principal's rights must fence subsequent nodes and release.
fn (h Harness) recheck_roles(host Host) ! {
	if 'roles' !in h.registry { return }
	if host.identify()!.principal()! != host.user { return error('Account changed') }
	current := host.open(h.root, false)!
	current.grants(host.user, host.actor)!
	if !contracts.rbac_recheck(h.broker.pin == current.broker.pin, current.broker.denied == h.broker.denied,
		current.broker.same_role_scope(h.broker)) {
		return error('Workflow access changed')
	}
}
