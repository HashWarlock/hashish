module contracts

// Recheck both the private turn and the read grant at every drain,
// including a final drain after releasing the writer lease.
pub fn signal_read(enabled bool, authorized bool, granted bool) bool
	ensures
		result == (enabled && authorized && granted)
{
	return enabled && authorized && granted
}

// Per task kind, 1 retires the old ID, 2 activates the new ID, 3 does both.
// A follow-up can replace one generation with another in a single commit.
pub fn signal_change(previous i64, current i64) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (previous == current || previous < 0 || current < 0)
		(result == 1) == (previous > 0 && current == 0)
		(result == 2) == (previous == 0 && current > 0)
		(result == 3) == (previous > 0 && current > 0 && previous != current)
{
	if previous == current || previous < 0 || current < 0 { return 0 }
	if previous == 0 { return 2 }
	if current == 0 { return 1 }
	return 3
}

// A restored task consumes its marker on its first dispatch, never on a
// status read or an early poll. Task IDs cannot be reused in a journal.
pub fn signal_resume(restored i64, current i64, invoked bool) bool
	ensures
		result == (invoked && current > 0 && restored == current)
{
	return invoked && restored == current && restored > 0
}

// Only an afterTools invocation consumes a restored batch. A bare reopen,
// a new tool dispatch and an explicit cancellation cannot replay results.
pub fn signal_replay(resumed bool, aborting bool, phase int, calls int, results int) bool
	ensures
		result == (resumed && !aborting && phase == 3 && calls > 0 && calls <= 8 && calls == results)
{
	return resumed && !aborting && phase == 3 && calls >= 1 && calls <= 8 && calls == results
}

// 0 faulted, 1 aborted, 2 done, 3 next checkpoint, 4 sleeping, 5 waiting.
// A superseded callback cannot report a second fault after cancellation.
// An unsuccessful abort write is a fault and cannot signal settlement.
pub fn signal_outcome(committed bool, interrupted bool, aborting bool, failed bool, route int) int
	ensures
		result >= 0 && result <= 5
		(result == 1) == ((!committed && interrupted) || (committed && aborting))
		result <= 1 || (committed && !aborting && !failed)
		(result == 2) == (committed && !aborting && !failed && route == 0)
		(result == 3) == (committed && !aborting && !failed && route == 1)
		(result == 4) == (committed && !aborting && !failed && route == 2)
		(result == 5) == (committed && !aborting && !failed && route == 3)
{
	if !committed { return if interrupted { 1 } else { 0 } }
	if aborting { return 1 }
	if failed || route < 0 || route > 3 { return 0 }
	return route + 2
}

// Entry and submission observations are effects of a successful write.
// A display-only journal record is never an observable transcript entry.
pub fn signal_publication(committed bool, internal bool, entry bool, settled bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (committed && !internal && entry && !settled)
		(result == 2) == (committed && !internal && !entry && settled)
{
	if !committed || internal || entry == settled { return 0 }
	return if entry { 1 } else { 2 }
}
