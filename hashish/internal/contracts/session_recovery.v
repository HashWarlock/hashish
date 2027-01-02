module contracts

// Report results. 0 stale, 1 request a snapshot, 2 behind, 3 apply.
// A snapshot from a new worker may reset the sequence. A delta may not.
pub fn session_report_fence(current bool, same bool, whole bool, previous i64, seq i64) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!current || previous < 0 || previous > 9007199254740991 || seq < 1 || seq > 9007199254740991)
		result != 2 || (same && seq <= previous)
		result != 1 || (!whole && (!same || seq > previous + 1))
		result != 3 || (current && (!same || seq > previous))
		result != 3 || whole || (same && seq == previous + 1)
{
	if !current || previous < 0 || previous > 9007199254740991 || seq < 1 || seq > 9007199254740991 { return 0 }
	if same && seq <= previous { return 2 }
	if whole || (same && seq == previous + 1) { return 3 }
	return 1
}

pub fn session_report_commit(decision int, bound bool, signed bool, current bool, open bool) bool
	ensures
		result == (decision == 3 && bound && signed && current && open)
{
	return decision == 3 && bound && signed && current && open
}

pub fn session_observed_time(before i64, reported i64) i64
	ensures
		result >= before && result >= reported
		result == before || result == reported
{
	if reported > before { return reported }
	return before
}

// An explicit zero clears a wake. Omitted fields keep their last value
// on changes and start from zero on a new snapshot.
pub fn session_observed_value(whole bool, given bool, before i64, reported i64) i64
	ensures
		!given || result == reported
		given || !whole || result == 0
		given || whole || result == before
{
	if given { return reported }
	if whole { return 0 }
	return before
}

pub fn session_pending(busy int, active bool, wake i64) bool
	ensures
		result == (busy >= 0 && wake >= 0 && (busy > 0 || active || wake > 0))
{
	return busy >= 0 && wake >= 0 && (busy > 0 || active || wake > 0)
}

pub fn session_resume(current bool, live bool, retiring bool, pending bool, in_flight int) bool
	ensures
		result == (current && live && !retiring && pending && in_flight >= 0 && in_flight < 4)
{
	return current && live && !retiring && pending && in_flight >= 0 && in_flight < 4
}

// The storage listing alone is never evidence of absence. Protect an
// archived workspace and an agent awaiting its deletion hooks too.
pub fn session_orphan(trusted bool, listed bool, read_ok bool, workspace bool, agent bool, retiring bool) bool
	ensures
		result == (trusted && listed && read_ok && !workspace && !agent && !retiring)
{
	return trusted && listed && read_ok && !workspace && !agent && !retiring
}

pub fn session_cleanup_step(current bool, detached bool, same bool, drained bool, approved bool) bool
	ensures
		result == (current && detached && same && drained && approved)
{
	return current && detached && same && drained && approved
}

pub fn session_retire_finish(ready bool, matched bool, steps int, completed int) bool
	ensures
		result == (ready && matched && steps >= 0 && steps <= 64 && steps == completed)
{
	return ready && matched && steps >= 0 && steps <= 64 && steps == completed
}

pub fn session_retry_delay(previous int) int
	ensures
		result >= 100 && result <= 5000
		previous < 100 || previous >= 5000 || result > previous
{
	if previous < 100 { return 100 }
	if previous >= 2500 { return 5000 }
	return previous * 2
}
