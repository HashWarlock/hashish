module contracts

// A keep names a switch on a particular kind. Distinguish a frozen
// (pending) field from a missing field and a JSON string from a boolean.
pub fn policy_protects(active bool, present bool, frozen bool, enabled bool) bool
	ensures
		result == (active && present && (frozen || enabled))
		(active && present) || !result
		!(active && present && frozen) || result
		!result || frozen || enabled
{
	if !active || !present { return false }
	return frozen || enabled
}

// 1 protects direct deletion for every caller, 2 protects a signed
// caller's removal or archive of a containing workspace. Moving a row
// and restoring a workspace are outside these operations.
pub fn policy_keep_refusal(protected bool, direct bool, signed bool, cutting bool, inside bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (protected && direct)
		(result == 2) == (protected && !direct && signed && cutting && inside)
		protected || result == 0
		direct || signed || result == 0
		direct || inside || result == 0
{
	if !protected { return 0 }
	if direct { return 1 }
	if signed && cutting && inside { return 2 }
	return 0
}
