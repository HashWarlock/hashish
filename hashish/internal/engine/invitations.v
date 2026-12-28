module engine

import hashish.internal.broker
import hashish.internal.contracts
import hashish.internal.model { field, registry_entries, sorted_keys, str_field, string_list }
import hashish.internal.storage { Invitation, offer_role, role_invitations, change_invitation }
import json2

fn invitation_value(item Invitation) json2.Any {
	state := if item.withdrawn > 0 { 'withdrawn' } else if item.accepted > 0 { 'accepted' } else { 'pending' }
	return {
		'id':         json2.Any(item.id)
		'role':       item.role
		'owner':      item.owner
		'user':       item.recipient
		'state':      state
		'createdMs':  item.created
		'expiresMs':  item.expires
		'acceptedMs': item.accepted
	}
}

// Preserve static assignments and direct exceptions as independent sources.
// Only accepted invitations in this product and policy enter the broker.
fn (h Harness) invitation_scope(user string) !([]string, []string, []Invitation) {
	mut roles := []string{}
	mut names := []string{}
	mut entries := []Invitation{}
	owners := string_list(h.registry, 'owners')
	if owners.len == 0 { return roles, names, entries }
	registry := registry_entries(h.registry, 'roles')
	for item in role_invitations(h.root, h.broker.product_id, h.broker.pin, user)! {
		scoped := item.recipient == user && item.owner in owners && item.role in registry
		if contracts.invite_active(item.created, item.expires, item.accepted, item.withdrawn != 0, scoped) {
			roles << item.role
			names << string_list(registry, item.role)
		}
		entries << item
	}
	return sorted_keys(roles), names, entries
}

// Re-evaluate the original owner's static permissions with their original
// agent. No role or authority is inferred from the recipient's exceptions.
fn (h Harness) may_invite(owner string, agent string, user string, role string) bool {
	issuer := h.grants(owner, agent) or { return false }
	binding := registry_entries(h.registry, 'principals')[user] or { return false }
	direct := !field(binding.as_map(), 'workflowOnly').bool()
	agents := string_list(binding.as_map(), 'agents')
	aliases := string_list(registry_entries(h.registry, 'roles'), role)
	held := broker.role_skills(h.registry, owner)
	mut allowed := true
	for name in aliases {
		if !contracts.invite_skill(name in held, agent_allows(h.broker, [agent], name),
			agent_allows(h.broker, agents, name)) {
			allowed = false
			break
		}
	}
	listed := owner in string_list(h.registry, 'owners') && !issuer.workflow_only
	return contracts.invite_authority(listed, owner != user, direct,
		role !in string_list(binding.as_map(), 'roles'), aliases.len, allowed)
}

fn (h Harness) invitation_request(host Host, op Operation, user string, owner bool, direct bool) !json2.Any {
	withdraw := op.action == 'access.withdraw'
	accept := op.action == 'access.accept'
	if !direct || (accept && user != host.user) || (!accept && (!owner || user == host.user)) {
		return error('Invitation unavailable')
	}
	b := h.broker
	if op.action == 'access.invite' {
		role := str_field(op.request, 'role')
		current := h.recheck_access(host)!
		allowed := current.may_invite(host.user, host.actor, user, role)
		return invitation_value(offer_role(h.root, b.product_id, b.pin, user, host.user,
			host.actor, role, allowed)!)
	}
	id := str_field(op.request, 'id')
	for item in role_invitations(h.root, b.product_id, b.pin, user)! {
		if item.id != id { continue }
		current := h.recheck_access(host)!
		allowed := if withdraw {
			host.user in string_list(current.registry, 'owners')
		} else {
			current.may_invite(item.owner, item.agent, user, item.role)
		}
		return invitation_value(change_invitation(h.root, b.product_id, b.pin, item,
			host.user, direct, allowed, withdraw)!)
	}
	return error('Invitation unavailable')
}
