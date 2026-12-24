module contracts

pub fn access_command(action string, count int) bool
	ensures
		result == ((action == 'show' && (count == 1 || count == 2))
			|| ((action == 'grant' || action == 'revoke') && count == 3))
{
	if action == 'show' { return count == 1 || count == 2 }
	return (action == 'grant' || action == 'revoke') && count == 3
}

// Exceptions are non-transitive. Only a product owner with an independent
// role and agent grant can extend an eligible recipient's skill selection.
pub fn owner_grant_allowed(owner bool, different bool, direct bool, in_role bool, can_use bool,
	recipient_allowed bool, already_in_role bool) bool
	ensures
		result == (owner && different && direct && in_role && can_use && recipient_allowed && !already_in_role)
{
	if !owner || !different || !direct { return false }
	return in_role && can_use && recipient_allowed && !already_in_role
}
