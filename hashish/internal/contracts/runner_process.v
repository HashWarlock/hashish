module contracts

// Pi Roam grants one minute to reach ready, including lock and startup.
// A shutdown or a lost link has a five-second grace. If the owner
// observes both expiries on one turn, only one termination is needed.
pub fn runner_terminate(active bool, ready bool, started i64, grace i64, now i64) bool
	ensures
		result == (active && started >= 0 && now >= started && grace >= -1 &&
			(grace == -1 || (grace >= started && now >= grace)) &&
			((!ready && now - started >= 60000) || (grace >= 0 && now - grace >= 5000)))
		!result || active
		!result || !ready || (grace >= 0 && now - grace >= 5000)
		!result || grace >= 0 || (!ready && now - started >= 60000)
{
	if !active || started < 0 || now < started || grace < -1 { return false }
	if grace >= 0 {
		if grace < started || now < grace { return false }
		if now - grace >= 5000 { return true }
	}
	return !ready && now - started >= 60000
}

// A stop never extends an existing termination deadline. A grace
// cannot outlive its generation or be armed after an observed exit.
pub fn runner_grace(active bool, previous i64, now i64) i64
	ensures
		result == -1 || (result >= 0 && result <= now && active)
		(result == -1) == (!active || now < 0 || previous < -1 || previous > now)
		result == -1 || previous != -1 || result == now
		result == -1 || previous < 0 || result == previous
{
	if !active || now < 0 || previous < -1 || previous > now { return -1 }
	return if previous == -1 { now } else { previous }
}

// The process' status decides how to publish its exit after the store
// barrier. 0 is a crash, 1 a clean stop, 2 a lost link. A nonzero exit
// during cleanup must never look like a successful handoff.
pub fn runner_exit(ready bool, stopping bool, success bool, signal bool, lost bool,
	fatal bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!fatal && stopping && (success || signal))
		(result == 2) == (!fatal && !stopping && ready && (success || lost))
		result == 0 || !fatal
		result != 1 || stopping
		result != 2 || ready
		!stopping || success || signal || result == 0
{
	if fatal { return 0 }
	if stopping {
		if success || signal { return 1 }
		return 0
	}
	if ready && (success || lost) { return 2 }
	return 0
}

// Only an active generation can lose its link. An explicit server
// close after cancellation means stop. A worker's own close waits
// for its exit or for grace expiry, even on an aborted route.
pub fn runner_disconnect(live bool, stopping bool, server bool, cancelled bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !live
		(result == 1) == (live && (stopping || (server && cancelled)))
		(result == 2) == (live && !stopping && server && !cancelled)
		(result == 3) == (live && !stopping && !server)
{
	if !live { return 0 }
	if stopping || (server && cancelled) { return 1 }
	if server { return 2 }
	return 3
}
