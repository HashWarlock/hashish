module broker

import hashish.internal.contracts
import hashish.internal.model { field, registry_entries, sorted_keys, string_list, valid_principal }
import json2

// The schema checks array shapes, name syntax and uniqueness. Resolve all
// references against this product before issuing any principal's broker.
fn validate_roles(policy map[string]json2.Any, skills map[string]Skill) ! {
	enabled := 'roles' in policy
	if !enabled && 'owners' in policy { return error('Product owners require a role registry') }
	roles := registry_entries(policy, 'roles')
	for role, aliases in roles {
		for alias in aliases.as_array() {
			if alias.str() !in skills { return error('Unknown skill in role ' + role) }
		}
	}
	users := registry_entries(policy, 'principals')
	for _, binding in users {
		grants := binding.as_map()
		if enabled != ('roles' in grants) {
			return error('Declare roles on every principal exactly when the product defines roles')
		}
		for role in string_list(grants, 'roles') {
			if role !in roles { return error('Unknown principal role: ' + role) }
		}
	}
	for owner in string_list(policy, 'owners') {
		only := field(field(users, owner).as_map(), 'workflowOnly').bool()
		if !contracts.rbac_owner_allowed(enabled, owner in users && valid_principal(owner), only) {
			return error('An owner must be a registered principal with direct access')
		}
	}
}

// role_skills resolves the static assignments from a validated registry.
// Ownership itself contributes no skills. The host adds any authenticated
// direct grants before restricting the caller's broker.
pub fn role_skills(policy map[string]json2.Any, user string) []string {
	if !valid_principal(user) { return []string{} }
	binding := registry_entries(policy, 'principals')[user] or { return []string{} }
	roles := registry_entries(policy, 'roles')
	mut selected := map[string]bool{}
	for role in string_list(binding.as_map(), 'roles') {
		aliases := roles[role] or { return []string{} }
		for alias in aliases.as_array() { selected[alias.str()] = true }
	}
	return sorted_keys(selected.keys())
}

// restrict creates an independent view. Repeated calls narrow the current
// scope. The master and delegated agents still pass through authorize.
pub fn (b Broker) restrict(names []string) Broker {
	mut selected := map[string]bool{}
	for name in names {
		if contracts.rbac_intersection(name in b.skills, b.limited, name in b.selected) {
			selected[name] = true
		}
	}
	return Broker{ ...b, limited: true, selected: selected }
}

// same_role_scope compares effective aliases independently of the registry
// pin. An unrestricted broker differs from a restricted broker even if the
// latter currently includes every registered skill.
pub fn (b Broker) same_role_scope(other Broker) bool {
	return contracts.rbac_same_scope(b.limited, other.limited, b.selected == other.selected)
}
