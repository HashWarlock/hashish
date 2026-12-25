module contracts

pub fn access_command(action string, count int) bool
	ensures
		result == ((action == 'show' && (count == 1 || count == 2))
			|| ((action == 'grant' || action == 'revoke') && count == 3))
{
	if action == 'show' { return count == 1 || count == 2 }
	return (action == 'grant' || action == 'revoke') && count == 3
}

// A principal may inspect their own assignment. Administering a different
// principal requires a listed owner who is allowed to act directly.
pub fn access_target(valid bool, same bool, listed bool, workflow_only bool) (allowed bool, owner bool)
	ensures
		owner == (listed && !workflow_only)
		allowed == (valid && (same || (listed && !workflow_only)))
		!allowed || same || owner
{
	direct_owner := listed && !workflow_only
	return valid && (same || direct_owner), direct_owner
}

// Exceptions are non-transitive. Only a product owner with an independent
// role and agent grant can extend an eligible recipient's skill selection.
fn owner_grant_allowed(owner bool, different bool, direct bool, in_role bool, can_use bool,
	recipient_allowed bool, already_in_role bool) bool
	ensures
		result == (owner && different && direct && in_role && can_use && recipient_allowed && !already_in_role)
{
	if !owner || !different || !direct { return false }
	return in_role && can_use && recipient_allowed && !already_in_role
}

// A well-formed change names a registered skill and another direct user.
// Revocation must remain possible after the owner's authority to exercise
// that skill disappears. Only an approved grant can add an exception.
pub fn owner_change(action string, owner bool, different bool, direct bool, registered bool,
	in_role bool, can_use bool, recipient_allowed bool, already_in_role bool) (valid bool, grant bool, revoke bool)
	ensures
		valid == ((action == 'access.grant' || action == 'access.revoke')
			&& owner && different && direct && registered)
		grant == (action == 'access.grant' && owner && different && direct && registered
			&& in_role && can_use && recipient_allowed && !already_in_role)
		revoke == (action == 'access.revoke' && owner && different && direct && registered)
		!grant || !revoke
		(!grant && !revoke) || valid
{
	if !owner || !different || !direct || !registered { return false, false, false }
	if action == 'access.revoke' { return true, false, true }
	if action != 'access.grant' { return false, false, false }
	return true, owner_grant_allowed(owner, different, direct, in_role, can_use,
		recipient_allowed, already_in_role), false
}
