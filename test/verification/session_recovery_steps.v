module contracts

fn session_delta_step(first bool, same bool, last i64, seq i64, signed bool, still bool) bool
	ensures
		!result || (signed && first && same && still)
		!result || (last >= 0 && seq == last + 1 && seq <= 9007199254740991)
{
	decision := session_report_fence(first, same, false, last, seq)
	return session_report_commit(decision, true, signed, still, true)
}

fn session_reset_step(whole bool, seq i64, still bool, closed bool) bool
	ensures
		result == (whole && seq >= 1 && seq <= 9007199254740991 && still && !closed)
{
	admitted := session_report_fence(true, false, whole, 9, seq)
	return session_report_commit(admitted, true, true, still, !closed)
}

fn session_duplicate_step(seq i64, whole bool) bool
	ensures
		!result
{
	first := session_report_fence(true, false, true, 0, seq)
	if first != 3 { return false }
	return session_report_commit(session_report_fence(true, true, whole, seq, seq), true, true, true, true)
}

fn session_wake_step(whole bool, supplied bool, old i64, next i64, live bool, slots int) bool
	ensures
		!result || (live && slots >= 0 && slots < 4)
		!result || (supplied && next > 0) || (!supplied && !whole && old > 0)
{
	wake := session_observed_value(whole, supplied, old, next)
	return session_resume(true, live, false, session_pending(0, false, wake), slots)
}

fn session_sweep_step(live bool, agent bool, detached bool, work bool) bool
	ensures
		!result
{
	orphan := session_orphan(true, true, true, live, agent, detached)
	start := session_resume(true, live, detached, work, 0)
	return orphan && start
}

fn session_cleanup_step_result(held bool, gone bool, same bool, drained bool, approved bool,
	steps int, done int, replaced bool) bool
	ensures
		!result || (held && gone && same && drained && approved && !replaced)
		!result || (done == steps && steps >= 0 && steps <= 64)
{
	ready := session_cleanup_step(held, gone, same, drained, approved)
	return session_retire_finish(ready, !replaced, steps, done)
}
