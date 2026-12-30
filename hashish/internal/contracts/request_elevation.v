module contracts

// Only the authenticated session may ask for Admin. Its worker does not
// need an existing role at the ancestor where it requests an elevation.
pub fn elevation_ask(signed bool, live bool, rank int, explicit bool, reason int) bool
	ensures
		result == (signed && live && rank >= 2 && rank <= 4 && !explicit && reason >= 1 && reason <= 500)
{
	return signed && live && rank >= 2 && rank <= 4 && !explicit && reason >= 1 && reason <= 500
}

// 0 refuse, 1 read the original receipt, 2 join, 3 raise, 4 replace.
// No new request or recipient list is created on an exact retry.
pub fn elevation_attempt(exact bool, path bool, pending bool, expired bool) int
	ensures
		result >= 0 && result <= 4
		(result == 1) == exact
		(result == 0) == (!exact && !path)
		(result == 2) == (!exact && path && pending && !expired)
		(result == 3) == (!exact && path && !pending)
		(result == 4) == (!exact && path && pending && expired)
{
	if exact { return 1 }
	if !path { return 0 }
	if !pending { return 3 }
	if expired { return 4 }
	return 2
}

// 0 ineligible, 1 current Admin, 2 owner fallback. A system owner's
// independent Admin grant counts as an ordinary grant.
pub fn elevation_recipient(rank int, owner bool, ordinary int) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (rank != 4)
		(result == 2) == (rank == 4 && owner && ordinary != 4)
{
	if rank != 4 { return 0 }
	if owner && ordinary != 4 { return 2 }
	return 1
}

pub fn elevation_respond(member bool, rank int) bool
	ensures
		result == (member && rank == 4)
{
	return member && rank == 4
}

// Re-evaluate the pre-write tree and roles at the writer. Declining
// needs no grant target. An indefinite grant uses an end of zero.
pub fn elevation_commit(member bool, rank int, now i64, expires i64, grant bool, share bool,
	live_path bool, narrower bool, until i64) bool
	ensures
		result == (member && rank == 4 && now >= 0 && now < expires && expires <= 9007199254740991
			&& (!grant || (share && live_path && narrower && (until == 0 || until > now) && until <= 9007199254740991)))
		!result || !grant || (share && live_path && narrower)
		!result || now < expires
{
	if !elevation_respond(member, rank) || now < 0 || now >= expires || expires > 9007199254740991 {
		return false
	}
	if !grant { return true }
	return share && live_path && narrower && (until == 0 || until > now) && until <= 9007199254740991
}

pub fn elevation_visible(eligible bool, granted bool, share bool) bool
	ensures
		result == (eligible && (!granted || share))
{
	return eligible && (!granted || share)
}

// A notice belongs to a live session at deletion time, independently
// of whether the place is still visible. Own withdrawals are silent.
pub fn elevation_notice(agent bool, live bool, self_drop bool, removed bool, expired bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!agent || !live || self_drop)
		(result == 1) == (agent && live && !self_drop && removed)
		(result == 2) == (agent && live && !self_drop && !removed && expired)
		(result == 3) == (agent && live && !self_drop && !removed && !expired)
{
	if !agent || !live || self_drop { return 0 }
	if removed { return 1 }
	if expired { return 2 }
	return 3
}

// 0 ignore, 1 choose a main, 2 use the committed choice, 3 forget.
pub fn elevation_route(pending bool, chosen bool, gone bool, delivered bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !pending
		(result == 1) == (pending && !gone && !chosen)
		(result == 2) == (pending && chosen && !gone && !delivered)
		(result == 3) == (pending && (gone || (chosen && delivered)))
{
	if !pending { return 0 }
	if gone { return 3 }
	if !chosen { return 1 }
	if delivered { return 3 }
	return 2
}

pub fn elevation_access_change(previous bool, current bool) bool
	ensures
		result == (previous != current)
{
	return previous != current
}
