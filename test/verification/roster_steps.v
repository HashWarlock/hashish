module contracts

fn roster_refresh_step(current bool, authorized bool, people bool, members bool, groups bool,
	assigned bool, eligible bool, owner bool) bool
	ensures
		!result || (current && authorized && people && members && groups && assigned && eligible && !owner)
{
	decision := roster_apply(current, authorized, people, members, groups)
	return roster_access(decision == 2, members, assigned, eligible, owner)
}

fn roster_disconnect_step(approved bool, present bool) bool
	ensures
		!result
{
	older := roster_apply(false, approved, true, true, true)
	return roster_access(older == 2, present, true, true, false)
}

fn roster_failure_step(people bool, membership bool) bool
	ensures
		result
{
	partial := roster_apply(true, true, people, membership, false)
	return roster_keep_grant(partial == 2, false) && !roster_access(partial == 2, true, true, true, false)
}

fn roster_delete_step(member bool, eligible bool) bool
	ensures
		!result
{
	removed := roster_apply(true, true, true, true, true)
	grant := roster_keep_grant(removed == 2, false)
	return roster_access(true, member, grant, eligible, false)
}

fn roster_expired_step(checked i64, now i64) bool
	ensures
		!result || (checked > 0 && checked <= now && now < checked + 360000)
{
	return roster_access(roster_fresh(checked, now), true, true, true, false)
}

fn roster_owner_step(verified bool, assigned bool, eligible bool) bool
	ensures
		!result
{
	include := roster_member(true, true, true)
	return roster_access(verified, include == 1, assigned, eligible, true)
}

fn roster_revoked_step(valid bool, known bool, held bool) bool
	ensures
		!result
{
	change := roster_assign(true, true, valid, known, held, true, 128)
	return roster_access(valid, true, change != 2, true, false)
}

fn roster_grant_step(issued bool, available bool, registered bool, held bool, eligible bool) bool
	ensures
		!result || (issued && available && registered && held && eligible)
{
	change := roster_assign(false, issued, available, registered, held, false, 0)
	return roster_access(available, registered, change == 1, eligible, false)
}

fn roster_retry_step(initial bool, second bool, third bool) bool
	ensures
		!result || (initial && second)
{
	count := if initial { 1 } else { 0 }
	return roster_report(second, count) && !roster_report(third, 2) && roster_next(!second) == 60000
}
