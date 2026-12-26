module contracts

// 0 ends the turn, 1 allows review of a single compaction, 2 follows
// the existing retry policy and budget. Pi waits for an owned child on
// branch 1. Vroom still requires authorization for a specific summary.
pub fn overflow_recovery(overflow bool, compacted bool, enabled bool, advances bool, retryable bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (overflow && !compacted && enabled && advances)
		(result == 2) == (!overflow && retryable)
		!overflow || result != 2
		!overflow || !compacted || result == 0
{
	if !overflow { return if retryable { 2 } else { 0 } }
	if compacted || !enabled || !advances { return 0 }
	return 1
}

// Completing a child without placing a summary leaves the request too large.
// This gate alone confers no permission to dispatch a model request.
pub fn overflow_resume(completed bool, placed bool) bool
	ensures
		result == (completed && placed)
{
	return completed && placed
}

// Neither permission to compact nor approval of a previous plan authorizes
// sharing a different selection or replaying a second overflow.
pub fn overflow_preapproved(allowed bool, consent bool, eligible bool, rejected bool,
	reviewable bool, resumed bool, same_plan bool) bool
	ensures
		result == (allowed && consent && eligible && rejected && reviewable && !resumed && same_plan)
		!result || (consent && !resumed && same_plan)
{
	if !allowed || !consent || !eligible || !same_plan { return false }
	return rejected && reviewable && !resumed
}

// Only a scheduled prompt whose first lease was actually granted at or
// after its start can be recovered. A release deadline is not a start.
pub fn overflow_timer(held bool, wake string, start i64, activated i64) bool
	ensures
		result == (!held && wake == 'time' && start >= 1 && start <= 8640000000000000
			&& activated >= start && activated <= 8640000000000000)
		!result || (!held && activated >= start && activated > 0)
{
	if held || wake != 'time' || start <= 0 || start > 8640000000000000 { return false }
	return activated >= start && activated <= 8640000000000000
}
