module contracts

// Test Things links are bearer capabilities. The product's addressed
// owner invitations use invitation.v and never accept a link as identity.
pub fn link_deadline_ms(now i64, duration i64) i64
	ensures
		result == -1 || (result >= now && result <= 9007199254740991)
		result == -1 || (now >= 0 && duration >= 0 && result - now == duration)
		(now < 0 || now > 9007199254740991 || duration < 0 || duration > 9007199254740991 - now) || result != -1
{
	if now < 0 || now > 9007199254740991 || duration < 0 || duration > 9007199254740991 - now {
		return -1
	}
	return now + duration
}

// A limit of zero is unlimited. A pending newcomer has already consumed
// the sole use but can resume an interrupted sign-in before spending it.
pub fn link_visible(same bool, copyable bool, pending bool, current bool, used i64, limit i64) bool
	ensures
		!result || (same && copyable && current && !pending && used >= 0)
		!result || limit == 0 || used < limit
		result == (same && copyable && current && !pending && used >= 0 && (limit == 0 || used < limit))
{
	return same && copyable && current && !pending && used >= 0 && (limit == 0 || used < limit)
}

// Invalid, expired, or open. Invocation order matters. Never disclose
// expiry or maker details to someone holding an invalid or spent link.
pub fn link_gate(matches bool, used i64, limit i64, pending bool, current bool) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (matches && used >= 0 && limit >= 0)
		result != 2 || current
		result != 1 || !current
		result == 0 || !pending || (limit == 1 && used == 1)
		result == 0 || pending || limit == 0 || used < limit
		(result != 0) == (matches && used >= 0 && limit >= 0
			&& ((pending && limit == 1 && used == 1) || (!pending && (limit == 0 || used < limit))))
{
	if !matches || used < 0 || limit < 0 || (pending && (limit != 1 || used != 1))
		|| (!pending && limit != 0 && used >= limit) {
		return 0
	}
	return if current { 2 } else { 1 }
}

// Redeemer modes are unnamed, named and signed-in. Answers are invalid,
// inviter, groupGone, asks, resume, make and join in that order.
pub fn link_decide(mode int, maker bool, usable bool, pending bool, known bool) int
	ensures
		result >= 0 && result <= 6
		result < 3 || (maker && mode >= 0 && mode <= 2)
		(result == 4) == (maker && pending && known && (mode == 0 || mode == 1))
		(result == 5) == (maker && !pending && usable && mode == 1)
		(result == 6) == (maker && !pending && usable && mode == 2 && known)
		(result == 3) == (maker && !pending && usable && mode == 0)
{
	if mode < 0 || mode > 2 { return 0 }
	if !maker { return 1 }
	if pending { return if mode != 2 && known { 4 } else { 0 } }
	if mode == 2 && !known { return 0 }
	if !usable { return 2 }
	if mode == 0 { return 3 }
	return if mode == 1 { 5 } else { 6 }
}

pub fn link_spend(matches bool, marked bool, same bool) bool
	ensures
		result == (matches && marked && same)
		!result || (same && marked)
{
	return matches && marked && same
}

// Only raise a direct grant. Equal and higher roles keep their author.
pub fn link_raise(prior int, offer int) bool
	ensures
		result == (prior >= 0 && prior < offer && offer <= 4)
		!result || (offer > 0 && offer > prior)
{
	return prior >= 0 && prior < offer && offer <= 4
}

pub fn link_sweep(expired bool, used i64, count int) bool
	ensures
		result == (expired && used == 0 && count >= 0 && count < 100)
		!result || (used == 0 && count + 1 <= 100)
{
	return expired && used == 0 && count >= 0 && count < 100
}

// Only a person created by the retiring source may be forgotten.
pub fn link_forget(owned bool, protected bool, retained bool) bool
	ensures
		result == (owned && !protected && !retained)
		!result || !protected
{
	return owned && !protected && !retained
}

pub fn link_check(admin bool, grouped bool, manager bool, usable bool) bool
	ensures
		result == (admin && (!grouped || (manager && usable)))
		!result || admin
		!result || !grouped || (manager && usable)
{
	return admin && (!grouped || (manager && usable))
}

// The writer lock serializes the authorization check with publication.
pub fn link_turn(start i64, now i64, expires i64, redeem bool, signed bool, authority bool) bool
	ensures
		!result || (start >= 0 && now >= start && signed && authority)
		!result || !redeem || now < expires
		result == (start >= 0 && now >= start && signed && authority && (!redeem || now < expires))
{
	return start >= 0 && now >= start && signed && authority && (!redeem || now < expires)
}
