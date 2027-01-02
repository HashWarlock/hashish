module contracts

fn session_restore_deadline(granted i64, until i64, now i64, restored bool, agent bool) bool
	ensures
		!(until > 0 && now >= until) || !result
		!result || restored && agent
{
	phase := session_phase(granted, until, now, restored, agent)
	return session_private(true, true, false, phase == 2)
}

fn session_takeback_turn(granted i64, until i64, opened i64, now i64, signed bool, live bool) bool
	ensures
		!result || (signed && live && opened <= now && (until == 0 || now < until))
{
	current := session_phase(granted, until, now, live, live)
	return session_withdraw(signed, live, current == 2, opened, now)
}

fn session_archive_both(place bool, worker bool, now i64) bool
	ensures
		!result || (place && worker && now >= 0)
{
	phase := session_phase(0, 0, now, place, worker)
	return workspace_admin(0, phase == 2)
}

fn session_hidden_name(live bool, path bool, share bool, active bool) bool
	ensures
		!result
{
	visibility := session_visibility(live, false, path)
	return session_dock(true, active, visibility == 2, share) >= 2
}

fn session_new_grant(live bool, target bool, session bool, now i64, until i64) bool
	ensures
		!result || (live && target && session)
		!result || (until == 0 || until > now)
{
	if !session_grant(live, target, false, true, session, now, until) { return false }
	return session_phase(now, until, now, live, session) == 2
}

fn session_outside_cut(live bool, stale bool, cycle bool, managed bool, inside bool) bool
	ensures
		!result || (live && !stale && !cycle && managed && !inside)
{
	move := session_move(live, true, true, stale, cycle, false)
	return session_prune(move, managed, inside)
}

fn session_due_removal(opened i64, until i64, now i64) bool
	ensures
		!result
{
	if session_delay(now, until) != 0 { return false }
	return session_phase(opened, until, now, false, false) != 0
}
