module contracts

// Applying a principal's skill list can only remove authority. In legacy
// policies there is no additional limit. An explicit empty list denies all.
pub fn rbac_intersection(permitted bool, limited bool, selected bool) bool
	ensures
		result == (permitted && (!limited || selected))
		!result || permitted
		!limited || selected || !result
		limited || result == permitted
{
	if !permitted { return false }
	return !limited || selected
}

// Ownership administers grants. A workflow-only principal cannot exercise
// that direct operation even if its agent is the master.
pub fn rbac_owner_allowed(enabled bool, registered bool, workflow_only bool) bool
	ensures
		result == (enabled && registered && !workflow_only)
		!result || registered
		!workflow_only || !result
{
	return enabled && registered && !workflow_only
}

// Unrestricted legacy access differs from an explicit empty selection,
// even if both brokers have identical alias maps.
pub fn rbac_same_scope(limited bool, current_limited bool, same_aliases bool) bool
	ensures
		result == ((limited == current_limited) && same_aliases)
		limited == current_limited || !result
{
	if limited != current_limited { return false }
	return same_aliases
}

// The registry pin does not capture live grant changes. A grant write
// must stay on the approved product. A workflow must retain exactly its
// original role ceiling across delegated calls and final release.
pub fn rbac_recheck(same_pin bool, same_directives bool, same_scope bool) bool
	ensures
		result == (same_pin && same_directives && same_scope)
		!result || same_scope
		same_directives || !result
{
	if !same_pin { return false }
	return same_directives && same_scope
}
