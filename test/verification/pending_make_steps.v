module contracts

fn pending_commit_window(committed bool, registered bool) bool
	ensures
		result == (!committed && registered)
{
	return pending_retire(true, true, committed, false, registered, false)
}

fn pending_restart_gate(previous int, interrupted bool, ready bool) int
	ensures
		(result == 1) == (interrupted && previous >= 4)
		result != 3 || (ready && (!interrupted || previous < 4))
{
	streak := pending_streak(previous, interrupted)
	return pending_dispatch(true, false, false, true, streak, false, ready, ready)
}

fn pending_fifth_crash(new_code bool) int
	ensures
		(result == 3) == new_code
		(result == 2) == !new_code
{
	a := pending_streak(0, true)
	b := pending_streak(a, true)
	c := pending_streak(b, true)
	d := pending_streak(c, true)
	gate := pending_dispatch(true, false, false, true, pending_streak(d, true), false, true, true)
	return pending_dispatch(true, false, false, true, 0, gate == 1 && !new_code, true, true)
}

fn pending_no_duplicate(claimed bool, interrupted bool, code bool) bool
	ensures
		result == (!claimed && code)
{
	return pending_dispatch(true, claimed, false, true, pending_streak(0, interrupted), false, code, true) == 3
}

fn pending_retry_stops_at_cut(home_gone bool, target_gone bool, ready bool) bool
	ensures
		result == (!home_gone && !target_gone && ready)
{
	cut := pending_cut(false, target_gone, home_gone)
	return pending_dispatch(!cut, false, false, true, 0, false, true, ready) == 3
}

fn pending_workspace_never_stores_input(input bool, parent bool, live bool) bool
	ensures
		result == (!input && parent && live)
{
	return pending_shape(true, input, parent, live, true)
}

fn pending_moved_thing(origin_gone bool, target_gone bool) bool
	ensures
		result == !target_gone
{
	gone := pending_cut(false, target_gone, false)
	return pending_shape(false, true, false, !gone, true) && (!origin_gone || !gone)
}

fn pending_cut_after_claim(workspace bool, home_gone bool, target_gone bool, success bool) int
	ensures
		!target_gone || result == 0
		workspace || !home_gone || result == 0
		result != 2 || success
{
	removed := pending_cut(workspace, target_gone, home_gone)
	return pending_ack(true, true, !removed, true, removed, success)
}

fn pending_stale_after_restore(epoch bool, current bool, success bool) int
	ensures
		(result == 0) == (!epoch || !current)
		(result == 1) == (epoch && current && !success)
{
	return pending_ack(true, true, current, epoch, false, success)
}

fn pending_retry_time(previous int, success bool) int
	ensures
		success || (result >= 1000 && result <= 60000)
		!success || result == 0
{
	action := pending_ack(true, true, true, true, false, success)
	return if action == 1 { pending_backoff(previous) } else { 0 }
}

fn pending_doubled_delay(previous int) int
	ensures
		result >= 2000 && result <= 60000
		previous < 15000 || result == 60000
{
	return pending_backoff(pending_backoff(previous))
}

fn pending_clean_after_error(previous int, attempts int) bool
	ensures
		result == (attempts > 0)
{
	return pending_record(attempts, pending_streak(previous, false), false, true)
}
