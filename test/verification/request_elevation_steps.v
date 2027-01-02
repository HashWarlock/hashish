module contracts

fn elevation_settled_retry(path bool, pending bool, expired bool) int
	ensures
		result == 1
{
	return elevation_attempt(true, path, pending, expired)
}

fn elevation_late_join(retry bool) int
	ensures
		result == 1 || result == 4
{
	return elevation_attempt(retry, true, true, true)
}

fn elevation_frozen_response(initial int, later int, owner bool, ordinary int) bool
	ensures
		!result || (initial == 4 && later == 4)
{
	member := elevation_recipient(initial, owner, ordinary) != 0
	return elevation_respond(member, later)
}

fn elevation_withdrawn_share(member bool, now i64, expires i64, until i64) bool
	ensures
		!result
{
	admitted := elevation_commit(member, 4, now, expires, true, true, true, true, until)
	return admitted && elevation_commit(member, 4, now, expires, true, false, true, true, until)
}

fn elevation_commit_expiry(opened i64, expires i64, until i64) bool
	ensures
		!result
{
	staged := elevation_commit(true, 4, opened, expires, true, true, true, true, until)
	return staged && elevation_commit(true, 4, expires, expires, true, true, true, true, until)
}

fn elevation_moved_session(now i64, expires i64, until i64) bool
	ensures
		!result
{
	ask := elevation_attempt(false, true, false, false)
	return ask == 3 && elevation_commit(true, 4, now, expires, true, true, false, true, until)
}

fn elevation_hides_history(eligible bool) bool
	ensures
		!result
{
	return elevation_visible(eligible, true, false)
}

fn elevation_restart_route(removed bool, expired bool) int
	ensures
		result == 2
{
	job := elevation_notice(true, true, false, removed, expired)
	first := elevation_route(job != 0, false, false, false)
	return elevation_route(job != 0, first == 1, false, false)
}

fn elevation_restore_silent(expired bool) int
	ensures
		result == 0
{
	job := elevation_notice(true, false, false, false, expired)
	return elevation_route(job != 0, false, false, false)
}

fn elevation_terminal_once(gone bool) int
	ensures
		result == 0
{
	state := elevation_route(true, true, gone, true)
	return elevation_route(state != 3, true, false, false)
}
