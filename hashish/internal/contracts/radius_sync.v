module contracts

// A frozen field can only stay unchanged. A bound field can also be
// written to its expected value. Locks only apply to their actual seed.
pub fn policy_field_write(active bool, seed bool, field bool, same bool, bound bool, matches bool) bool
	ensures
		result == (!active || !seed || !field || same || (bound && matches))
		!same || result
		!result || same || !active || !seed || !field || bound
{
	if !active || !seed || !field { return true }
	return same || (bound && matches)
}

pub fn policy_effects_open(installed bool, registered bool, gated bool) bool
	ensures
		result == (installed && registered && !gated)
{
	return installed && registered && !gated
}

// 0 leave alone, 1 create or reclaim by key, 2 remove, 3 compensate
// an archived removal, 4 forget a manual deletion, 5 forget a place only.
pub fn radius_follow(open bool, on bool, connected bool, made bool, exists bool, archived bool, held bool) int
	ensures
		result >= 0 && result <= 5
		open || result == 0
		(result == 1) == (open && on && connected && !made)
		(result == 2) == (open && made && exists && !on && !archived && !held)
		(result == 3) == (open && made && exists && !on && (archived || held))
		(result == 4) == (open && made && !exists && !held)
		(result == 5) == (open && made && !exists && held)
{
	if !open { return 0 }
	if !made {
		if on && connected { return 1 }
		return 0
	}
	if !exists {
		if held { return 5 }
		return 4
	}
	if on { return 0 }
	if archived || held { return 3 }
	return 2
}

pub fn radius_authority(approved bool, valid bool, signed bool, owner bool, delegated bool, cancelled bool) bool
	ensures
		result == (approved && valid && !cancelled && (delegated || (signed && owner)))
		!cancelled || !result
		delegated || !result || (signed && owner)
{
	return approved && valid && !cancelled && (delegated || (signed && owner))
}
