module contracts

// Every tracked call owns one count on each distinct ID. Reject an
// overfull counter before mutating either side of a call.
pub fn thing_call_enter(running int, watched bool, starts i64) bool
	ensures
		result == (running >= 0 && running < 2147483647 && starts >= 0
			&& (!watched || starts < 9223372036854775807))
		!result || running + 1 > 0
		!result || !watched || starts + 1 > starts
{
	return running >= 0 && running < 2147483647 && starts >= 0
		&& (!watched || starts < 9223372036854775807)
}

pub fn thing_call_leave(running int) int
	ensures
		(result == -1) == (running <= 0)
		result >= -1 && (running <= 0 || result < running)
		(result == 0) == (running == 1)
		result < 0 || result + 1 == running
{
	if running <= 0 { return -1 }
	return running - 1
}

// 0 stale or stopped, 1 quiet, 2 still busy, 3 overlapped and now idle.
// A write can run entirely between the two samples.
pub fn thing_call_quiet(valid bool, before int, running int, starts i64, now i64) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!valid || before < 0 || running < 0 || starts < 0 || now < starts)
		(result == 1) == (valid && before == 0 && running == 0 && starts >= 0 && now == starts)
		result != 2 || running > 0
		result != 3 || (running == 0 && (before > 0 || starts < now))
		before == 0 || result != 1
		now == starts || result != 1
{
	if !valid || before < 0 || running < 0 || starts < 0 || now < starts { return 0 }
	if running != 0 { return 2 }
	if before > 0 || starts != now { return 3 }
	return 1
}

// A stopped job never invokes a callback, including after an idle wakeup.
pub fn thing_call_ready(live bool, cancelled bool, retry bool, running int) bool
	ensures
		result == (live && !cancelled && running >= 0 && (!retry || running == 0))
		!result || !cancelled
		!result || !retry || running == 0
{
	return live && !cancelled && running >= 0 && (!retry || running == 0)
}
