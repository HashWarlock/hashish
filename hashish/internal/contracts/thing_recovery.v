module contracts

// A failed finish and a cancellation are not new attempts. Only the
// interrupted body of a persistent rerun job can transfer its key.
pub fn thing_job_chain(persistent bool, finishing bool, interrupted bool, crashes int,
	valid bool, fresh bool) bool
	ensures
		result == (persistent && finishing && interrupted && crashes == 5 && valid && fresh)
		!result || (finishing && interrupted && crashes == 5)
		fresh || !result
{
	return persistent && finishing && interrupted && crashes == 5 && valid && fresh
}

// The host owns registration identities. Rewrapping the same contribution
// or refreshing a different plugin cannot release this kind's crash gate.
pub fn thing_hook_gate(chained_here bool, passed bool, changed bool, present bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!present || (chained_here && !passed && !changed))
		(result == 2) == (present && chained_here && !passed && changed)
		(result == 1) == (present && (!chained_here || passed))
		result == 0 || present
{
	if !present { return 0 }
	if !chained_here || passed { return 1 }
	if !changed { return 0 }
	return 2
}

pub fn thing_hook_edit(live bool, allowed bool, expected int, current int, valid bool) int
	ensures
		(result > 0) == (live && allowed && expected == current && current >= 0 && current < 2147483647 && valid)
		result == 0 || result == current + 1
		result >= 0
		valid || result == 0
{
	if !live || !allowed || expected != current || current < 0 || current >= 2147483647 || !valid {
		return 0
	}
	return current + 1
}

// No old invocation can commit after a store reload or a change of owner.
// 0 reject, 1 settle the successful run, 2 persist one failed attempt.
pub fn thing_hook_result(live bool, same_store bool, current bool, allowed bool, completed bool) int
	ensures
		result >= 0 && result <= 2
		(result > 0) == (live && same_store && current && allowed)
		result != 1 || completed
		result != 2 || !completed
		same_store || result == 0
{
	if !live || !same_store || !current || !allowed { return 0 }
	if completed { return 1 }
	return 2
}

// A delivery has a local retry clock. Avoid multiplying an unbounded
// attempt counter. Persisted attempt counts are independent of the delay.
pub fn thing_retry_delay(previous int) int
	ensures
		result == 0 || (result >= 1000 && result <= 60000)
		(result == 0) == (previous < 0 || previous > 60000)
		previous != 0 || result == 1000
		previous < 1000 || previous > 29999 || result == previous * 2
		previous < 30000 || previous > 60000 || result == 60000
{
	if previous < 0 || previous > 60000 { return 0 }
	if previous < 1000 { return 1000 }
	if previous >= 30000 { return 60000 }
	return previous * 2
}

pub fn thing_retry_time(now i64, elapsed int) i64
	ensures
		result == -1 || (result >= now && result >= 0 && result <= 9007199254740991)
		result == -1 || result - now == elapsed
		(result != -1) == (now >= 0 && now <= 9007199254740991 && elapsed >= 0 && elapsed <= 86400000
			&& now <= 9007199254740991 - elapsed)
{
	if now < 0 || now > 9007199254740991 || elapsed < 0 || elapsed > 86400000
		|| now > 9007199254740991 - elapsed {
		return -1
	}
	return now + elapsed
}
// Index zero invokes the kind hook. Indices 1..owners invoke cleanups.
// -1 rejects invalid state, zero retries, owners + 1 settles.
pub fn thing_retire_step(index int, owners int, success bool) int
	ensures
		(result < 0) == (index < 0 || owners < 0 || owners > 64 || index > owners)
		result <= 65
		result < 0 || (result == 0) == !success
		result <= 0 || result == index + 1
		result <= 0 || ((result > owners) == (index == owners))
{
	if index < 0 || index > owners || owners < 0 || owners > 64 { return -1 }
	if !success { return 0 }
	return index + 1
}
