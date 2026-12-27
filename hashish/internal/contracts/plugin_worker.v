module contracts

// One active operation on a shared worker handle. Unknown methods and
// oversized requests do not take the lease or disturb a call in progress.
pub fn plugin_take(closed bool, busy bool, listed bool, bytes int) bool
	ensures
		result == (!closed && !busy && listed && bytes > 1 && bytes <= 4096)
		!result || (!closed && !busy)
{
	if closed || busy || !listed { return false }
	return bytes >= 2 && bytes <= 4096
}

// Exclusive Unix expiry. A call is bounded by both the worker grant and
// the grant for the exact member. Startup requires only the worker grant.
pub fn plugin_lease(now i64, worker i64, member i64, calling bool) i64
	ensures
		(result != 0) == (now > 0 && worker > now && (!calling || member > now))
		result == 0 || (result > now && result <= worker && (!calling || result <= member))
		result == 0 || result == worker || (calling && result == member)
{
	if now <= 0 || worker <= now { return 0 }
	if !calling { return worker }
	if member <= now { return 0 }
	if member < worker { return member }
	return worker
}

// Renewing a lease cannot revive a reply that outlived its original grant.
pub fn plugin_publish(start i64, end i64, lease i64, current i64, closed bool) bool
	ensures
		result == (start > 0 && end >= start && end < lease && end < current && !closed)
		!result || (lease > start && current > start)
{
	if closed || start <= 0 || end < start { return false }
	return end < lease && end < current
}

// 0 no action, 1 mark closing, 2 release now. Closing a busy handle
// leaves its pipes with the current operation until that operation ends.
pub fn plugin_release(closed bool, busy bool, finishing bool, failed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!finishing && !closed && busy)
		(result == 2) == ((!finishing && !closed && !busy) ||
			(finishing && busy && (closed || failed)))
		result != 2 || finishing || !busy
{
	if finishing {
		if busy && (closed || failed) { return 2 }
		return 0
	}
	if closed { return 0 }
	if busy { return 1 }
	return 2
}

// A private exchange expects exactly [started, ready] on startup or
// [busy, result, idle] for a call. A state not on that path is terminal.
pub fn plugin_frame(calling bool, index int, kind int, ticket bool) bool
	ensures
		result == (ticket && ((!calling && ((index == 0 && kind == 1) || (index == 1 && kind == 2))) ||
			(calling && ((index == 0 && kind == 3) || (index == 1 && kind == 4) || (index == 2 && kind == 5)))))
		!result || (index >= 0 && index <= 2 && ticket)
		!result || kind != 4 || (calling && index == 1)
{
	if !ticket || index < 0 { return false }
	if calling { return index <= 2 && kind == 3 + index }
	return index <= 1 && kind == 1 + index
}

// A bounded operation has one deadline shared by all its frames.
pub fn plugin_budget(elapsed i64, timeout int, bytes int, diagnostics int, alive bool) bool
	ensures
		result == (alive && elapsed >= 0 && elapsed < timeout && timeout <= 30000 &&
			bytes >= 0 && bytes <= 12288 && diagnostics >= 0 && diagnostics <= 65536)
		!result || (timeout > 0 && elapsed < 30000)
{
	if !alive || elapsed < 0 || elapsed >= timeout || timeout > 30000 { return false }
	return bytes >= 0 && bytes <= 12288 && diagnostics >= 0 && diagnostics <= 65536
}
