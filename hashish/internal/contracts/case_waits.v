module contracts

// 0 refuse, 1 attach, 2 return a detached signal, 3 abort a late page wait.
// IDs increase for the whole case so a stale settle cannot remove a newer wait.
pub fn wait_admit(ended bool, pending bool, count int, serial i64) int
	ensures
		result >= 0 && result <= 3
		(result == 2) == (ended && !pending)
		(result == 3) == (ended && pending)
		(result == 1) == (!ended && count >= 0 && count < 4096 && serial >= 0 && serial < 2147483647)
		ended || result <= 1
{
	if ended {
		if pending { return 3 }
		return 2
	}
	if count < 0 || count >= 4096 || serial < 0 || serial >= 2147483647 { return 0 }
	return 1
}

// One pending wait has one owner. Named waits are retained even after an answer.
pub fn wait_remove(ended bool, present bool, pending bool) bool
	ensures
		result == (!ended && present && pending)
		!result || (present && pending)
		!ended || !result
{
	return !ended && present && pending
}

// 0 forget, 1 cancel silently, 2 cancel and describe. Called on the drained set.
pub fn wait_end(abort_case bool, pending bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == abort_case
		(result == 1) == (!abort_case && pending)
		!pending || result != 0
{
	if abort_case { return 2 }
	if pending { return 1 }
	return 0
}

// 0 stop, 1 retry, 2 deliver. Recheck cancellation after the probe returns.
pub fn wait_poll(active bool, aborted bool, readable bool, accepted bool) int
	ensures
		(result == 0) == (!active || aborted)
		(result == 1) == (active && !aborted && (!readable || !accepted))
		(result == 2) == (active && !aborted && readable && accepted)
		result >= 0 && result <= 2
{
	if !active || aborted { return 0 }
	if readable && accepted { return 2 }
	return 1
}

// A page is noted once per live case, even when reused by several cases.
// 0 ignore, 1 register, 2 refuse (no partial insertion).
pub fn wait_note(active bool, known bool, count int, admitted bool) int
	ensures
		(result == 0) == (!active || known)
		(result == 1) == (active && !known && count >= 0 && count < 64 && admitted)
		(result == 2) == (active && !known && (count < 0 || count >= 64 || !admitted))
		result >= 0 && result <= 2
{
	if !active || known { return 0 }
	if count < 0 || count >= 64 || !admitted { return 2 }
	return 1
}

pub fn wait_crash(crash bool, expected bool) bool
	ensures
		result == (crash && !expected)
		!expected || !result
{
	return crash && !expected
}

// Recognized warnings are recorded. Only unapproved ones fail teardown.
pub fn wait_warning(matches bool, allowed bool) int
	ensures
		(result == 0) == !matches
		(result == 1) == (matches && allowed)
		(result == 2) == (matches && !allowed)
		result >= 0 && result <= 2
{
	if !matches { return 0 }
	if allowed { return 1 }
	return 2
}

// 0 passed, 1 body failed, 2 teardown failed, 3 case timed out.
pub fn wait_finish(timeout bool, passed bool, clean bool) int
	ensures
		(result == 0) == (!timeout && passed && clean)
		(result == 1) == (!timeout && !passed && clean)
		(result == 2) == (!timeout && !clean)
		(result == 3) == timeout
		result >= 0 && result <= 3
{
	if timeout { return 3 }
	if !clean { return 2 }
	if !passed { return 1 }
	return 0
}
