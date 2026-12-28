module contracts

// Invitations are addressed to an approved principal. The invitation ID is
// a selector. Only the authenticated recipient can accept, with no arguments
// for a different identity, role or product.
pub fn invite_command(action string, count int) bool
	ensures
		result == ((action == 'accept' && count == 2)
			|| ((action == 'invite' || action == 'withdraw') && count == 3))
{
	if action == 'accept' { return count == 2 }
	return (action == 'invite' || action == 'withdraw') && count == 3
}

// Test each skill in the reviewed role at issuance and again at redemption.
// An owner cannot delegate a permission obtained through another invitation.
pub fn invite_skill(static_grant bool, issuer_agent bool, recipient_agent bool) bool
	ensures
		result == (static_grant && issuer_agent && recipient_agent)
		!static_grant || !issuer_agent || !recipient_agent || result
{
	return static_grant && issuer_agent && recipient_agent
}

pub fn invite_authority(owner bool, different bool, direct bool, eligible_role bool,
	skills int, all_allowed bool) bool
	ensures
		result == (owner && different && direct && eligible_role && skills > 0 && all_allowed)
		!result || (different && direct && owner)
		skills > 0 || !result
{
	if !owner || !different || !direct { return false }
	return eligible_role && skills > 0 && all_allowed
}

// Pi's default acceptance window is seven days, exclusive of the deadline.
// Leave zero for an invalid clock instead of overflowing the stored expiry.
pub fn invite_deadline(created i64) i64
	ensures
		(result == 0) == (created <= 0 || created > 9223372036249975807)
		result == 0 || (result > created && result - created == 604800000)
		result >= 0
{
	if created <= 0 || created > 9223372036249975807 { return 0 }
	return created + 604800000
}

pub fn invite_slot(authorized bool, duplicate bool, count int) bool
	ensures
		result == (authorized && !duplicate && count >= 0 && count < 128)
		!result || (count + 1 >= 1 && count + 1 <= 128)
{
	return authorized && !duplicate && count >= 0 && count < 128
}

pub fn invite_open(created i64, expires i64, now i64, accepted bool, withdrawn bool) bool
	ensures
		result == (created > 0 && now >= created && now < expires && !accepted && !withdrawn)
		!result || (now > 0 && expires > created)
		now < expires || !result
{
	return !withdrawn && !accepted && created > 0 && created <= now && now < expires
}

pub fn invite_redeem(open bool, same_recipient bool, direct bool, issuer_allowed bool,
	unchanged bool) bool
	ensures
		result == (open && same_recipient && direct && issuer_allowed && unchanged)
		!result || (same_recipient && issuer_allowed)
		unchanged || !result
{
	return open && same_recipient && direct && issuer_allowed && unchanged
}

// Withdrawal removes this source even after acceptance. It does not depend
// on continuing authority to grant the role or exercise any of its skills.
pub fn invite_withdraw(owner bool, different bool, unchanged bool, withdrawn bool) bool
	ensures
		result == (owner && different && unchanged && !withdrawn)
		!result || owner
{
	return owner && different && unchanged && !withdrawn
}

// Expiration only limits initial acceptance. The resulting role persists
// across restarts until its source is withdrawn or its scope no longer matches.
pub fn invite_active(created i64, expires i64, accepted i64, withdrawn bool, scoped bool) bool
	ensures
		result == (created > 0 && accepted >= created && accepted < expires && !withdrawn && scoped)
		!result || (accepted > 0 && expires > created)
		!withdrawn || !result
{
	return scoped && !withdrawn && created > 0 && created <= accepted && accepted < expires
}
