module contracts

// A permission to call from a script can never grant a direct call.
pub fn code_scope_step(granted bool, enabled bool, script bool) bool
	ensures
		result == (granted && enabled && script)
{
	if code_admit(false, false, script, enabled, granted) { return false }
	return code_admit(true, false, script, enabled, granted)
}

// A parked script does nothing before its addressed answer. The accepted
// answer leads to one intent. Recovery never consumes that answer again.
pub fn code_wake_step(same bool, approved bool, expired bool) bool
	ensures
		result == (same && approved && !expired)
{
	if code_action(1, true, false, false, false, expired) != 1 { return false }
	if code_action(2, true, false, true, true, false) != 0 { return false }
	if !code_answer(2, same, approved, expired) { return false }
	if code_answer(3, true, true, false) { return false }
	return code_action(3, true, false, false, false, false) == 2
}

// A lost process destroys its single-use right to execute. Only an
// explicitly replayable tool may run again after that point.
pub fn code_restart_step(saved bool, current bool, expired bool) int
	ensures
		(result == 3) == (saved && current && !expired)
		(result == 4) == ((!saved || !current) && !expired)
		(result == 5) == expired
{
	if code_action(4, false, true, saved, current, false) != 3 { return -1 }
	return code_action(4, false, false, saved, current, expired)
}

pub fn code_record_step(index int, total int, same bool) bool
	ensures
		result == (index >= 0 && index < total && total <= 16 && same)
{
	next := code_cursor(index, total, true, same, false)
	if next <= 0 { return false }
	if code_cursor(index, total, true, same, true) != -1 { return false }
	return code_cursor(next, total, true, false, false) == -1
}

pub fn code_late_step(start i64, earlier i64, now i64, timeout i64, open bool, allowed bool) bool
	ensures
		result == (start > 0 && earlier >= start && now >= earlier && timeout > 0 &&
			timeout <= 2147483647 && now - start < timeout && open && allowed)
{
	if timeout <= 0 || code_time(start, start, earlier, timeout) != 0 { return false }
	last := code_time(start, earlier, now, timeout)
	return code_publish(true, allowed, open, last != 0)
}
