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
