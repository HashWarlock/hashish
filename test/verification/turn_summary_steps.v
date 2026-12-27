module contracts

pub fn compact_choice_step(first int, second int) int
	requires
		first >= 1
		first <= 2
		second >= 1
		second <= 2
	ensures
		result == first
{
	after_error := turn_summary_choice(0, 2, true)
	decided := turn_summary_choice(after_error, first, false)
	return turn_summary_choice(decided, second, false)
}

pub fn compact_reset_step(head i64, kept i64, reset i64) i64
	requires
		head >= 0
		kept > head
		reset > kept
	ensures
		result == reset
{
	if turn_summary_place(false, true, false, head, kept, kept) != 2 { return 0 }
	resolve := turn_summary_place(false, true, true, reset, kept, kept)
	// A monotone head alone could hide an invalid marker at the old cut.
	if resolve != 1 { return 0 }
	return turn_summary_head(reset, kept, resolve == 3)
}

pub fn compact_abort_step(run i64, background bool) bool
	requires
		run > 0
	ensures
		result == background
{
	mode := turn_summary_start(false, false, true, false, if background { 1 } else { 2 }, true)
	owner := if mode == 2 { i64(0) } else { run }
	stopped := turn_summary_cancel(owner, run, false, true)
	return turn_summary_publish(true, true, !stopped, 2, owner, 0)
}

pub fn compact_poll_step(now i64, due i64, used int, max_polls int) bool
	requires
		now > 0
		due > 0
		used >= 0
		max_polls >= 1
		max_polls <= 256
	ensures
		result == (now >= due && used < max_polls)
{
	phase := turn_summary_dispatch(3, now, due, used, max_polls, true)
	if phase == 2 || turn_summary_charge(phase, false, true) { return false }
	if turn_summary_publish(true, true, false, phase, 0, 0) { return false }
	return turn_summary_charge(phase, true, turn_summary_publish(true, true, true, phase, 0, 0))
}
