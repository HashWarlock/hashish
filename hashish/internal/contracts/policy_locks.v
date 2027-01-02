module contracts

// 0 ignore, 1 wait for a fresh attempt, 2 install, 3 release the Pi
// lock, 4 hold a stronger lock closed. Only a matching read can install.
pub fn policy_settle(current bool, held bool, applying bool, gated bool, read bool, matches bool, local bool) int
	ensures
		result >= 0 && result <= 4
		(result == 2) == (current && !held && read && applying && gated && matches)
		(result == 1) == (current && !held && read && (!applying || !gated))
		(result == 3) == (current && !held && gated && local && (!read || (applying && !matches)))
		(result == 4) == (current && !held && gated && !local && (!read || (applying && !matches)))
		(current && !held) || result == 0
{
	if !current || held { return 0 }
	if read && (!applying || !gated) { return 1 }
	if !gated { return 0 }
	if read && matches { return 2 }
	if local { return 3 }
	return 4
}

// Only the deadline for this registration, request and attempt can fire.
pub fn policy_deadline(current bool, applying bool, same_attempt bool, same_start bool) bool
	ensures
		result == (current && applying && same_attempt && same_start)
{
	return current && applying && same_attempt && same_start
}

// 0 unchanged, 1 seed alone, 2 every row, 3 every row and access.
pub fn policy_rejudge(before bool, after bool, same_seed bool, same_state bool, seeded bool) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == ((before != after) || (before && after && !same_seed))
		(result == 2) == (before && after && same_seed && !same_state && !seeded)
		(result == 1) == (before && after && same_seed && !same_state && seeded)
{
	if !before && !after { return 0 }
	if before != after || !same_seed { return 3 }
	if same_state { return 0 }
	if seeded { return 1 }
	return 2
}
