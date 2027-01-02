module contracts

// Start a process (1), join the running process (2), or refuse (0).
// A page remains pinned to its original browser generation.
pub fn browser_acquire(ended bool, idle bool, ready bool, launched int, live int, fresh bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!ended && fresh && idle && !ready && live == 0 && launched >= 0 && launched < 4096)
		(result == 2) == (!ended && fresh && ready && !idle && live >= 0 && live < 32 && launched > 0 && launched <= 4096)
		result != 1 || launched + 1 <= 4096
		result == 0 || live + 1 <= 32
{
	if ended || !fresh || idle == ready || live < 0 || live >= 32 { return 0 }
	if idle && live == 0 && launched >= 0 && launched < 4096 { return 1 }
	if ready && launched > 0 && launched <= 4096 { return 2 }
	return 0
}

pub fn browser_retire_process(ended bool, runner bool, starting bool, failed bool, live int) bool
	ensures
		result == (ended || failed || (!runner && !starting && live == 0))
		!ended || result
		!failed || result
		result || runner || starting || live != 0
{
	return ended || failed || (!runner && !starting && live == 0)
}

// Only the owned child receives a signal. No process found by searching
// for its profile ever reaches this decision. A failed startup skips the
// initial five-second grace, preserving five seconds after termination.
pub fn browser_stop_step(owned bool, exited bool, startup bool, sent_term bool, sent_kill bool,
	elapsed i64) int
	ensures
		result >= 0 && result <= 3
		result == 0 || (owned && elapsed >= 0)
		(result == 3) == (owned && exited && elapsed >= 0)
		result != 1 || (!exited && !sent_term && !sent_kill && (startup || elapsed >= 5000))
		result != 2 || (!exited && sent_term && !sent_kill && elapsed >= 5000)
		!sent_kill || result == 0 || result == 3
{
	if !owned || elapsed < 0 { return 0 }
	if exited { return 3 }
	if sent_kill || elapsed < 5000 && (sent_term || !startup) { return 0 }
	if sent_term { return 2 }
	return 1
}

// No profile removal until the owner exited. Wait for other processes
// that name this exact directory, without signalling them.
pub fn browser_remove_profile(same bool, exited bool, helpers bool, elapsed i64) bool
	ensures
		result == (same && exited && elapsed >= 0 && (!helpers || elapsed >= 5000))
		!result || (same && exited)
		!result || !helpers || elapsed >= 5000
{
	return same && exited && elapsed >= 0 && (!helpers || elapsed >= 5000)
}
