module contracts

// Pi resolveAgent separates direct model calls and calls from tools.
// Neither a visible name nor a script grant admits a direct call.
pub fn code_admit(nested bool, offered bool, callable bool, script_enabled bool, granted bool) bool
	ensures
		result == (granted && ((!nested && offered) || (nested && script_enabled && callable)))
{
	if !granted { return false }
	if nested { return script_enabled && callable }
	return offered
}

// An absolute Unix millisecond deadline survives a restart. Zero means
// the script has no deadline. Time cannot go backwards in the journal.
pub fn code_time(start i64, previous i64, now i64, timeout i64) int
	ensures
		(result == -1) == (start <= 0 || previous < start || now < previous ||
			timeout < 0 || timeout > 2147483647)
		result >= -1 && result <= 1
		result < 0 || (result == 1) == (timeout > 0 && now - start >= timeout)
{
	if start <= 0 || previous < start || now < previous || timeout < 0 || timeout > 2147483647 {
		return -1
	}
	if timeout > 0 && now - start >= timeout { return 1 }
	return 0
}

// 0 idle, 1 ready, 2 waiting, 3 approved, 4 committed intent, 5/6 terminal.
// Actions are 0 stop, 1 park, 2 record intent, 3 execute, 4 interrupt, 5 expire.
// A fresh intent is local to the current owner. It is never restored.
pub fn code_action(phase int, gated bool, fresh bool, saved_safe bool, safe bool, expired bool) int
	ensures
		result >= 0 && result <= 5
		(result == 0) == (phase < 1 || phase > 4 || (phase == 2 && !expired))
		(result == 1) == (phase == 1 && gated && !expired)
		(result == 2) == (!expired && ((phase == 1 && !gated) || phase == 3))
		(result == 3) == (phase == 4 && !expired && (fresh || (saved_safe && safe)))
		(result == 4) == (phase == 4 && !expired && !fresh && (!saved_safe || !safe))
		(result == 5) == (phase >= 1 && phase <= 4 && expired)
{
	if phase < 1 || phase > 4 { return 0 }
	if expired { return 5 }
	if phase == 2 { return 0 }
	if phase == 1 && gated { return 1 }
	if phase != 4 { return 2 }
	if fresh || (saved_safe && safe) { return 3 }
	return 4
}

// A grant is tied to this script and call. An accepted answer can never
// be changed by a later signal for the same key.
pub fn code_answer(phase int, same bool, granted bool, expired bool) bool
	ensures
		result == (phase == 2 && same && granted && !expired)
{
	return granted && same && phase == 2 && !expired
}

// An outcome consumes one outstanding intent. No later call may run
// until its predecessor's result is in the same commit as the new cursor.
pub fn code_cursor(index int, total int, intent bool, same_key bool, recorded bool) int
	ensures
		(result > 0) == (index >= 0 && index < total && total <= 16 && intent && same_key && !recorded)
		result == -1 || (result == index + 1 && result <= total && result <= 16)
{
	if index < 0 || index >= total || total > 16 || !intent || !same_key || recorded { return -1 }
	return index + 1
}

// Recheck the original scope after every callback. Close is final.
pub fn code_publish(started bool, current bool, open bool, expired bool) bool
	ensures
		result == (started && current && open && !expired)
{
	return started && current && open && !expired
}
