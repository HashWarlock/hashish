module contracts

// 0 ignore a forwarded or duplicate object, 1 count before first send,
// 2 count a known key, 3 retain a new key, 4 account for a dropped key.
// Bound disconnected pages and bursts across the minute boundary too.
pub fn collector_action(seen bool, pending bool, known bool, news int, queued int) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == seen
		(result == 1) == (!seen && pending)
		(result == 2) == (!seen && !pending && known)
		(result == 3) == (!seen && !pending && !known && news >= 0 && news < 20 && queued >= 0 && queued < 20)
		result != 4 || (!seen && !pending && !known)
{
	if seen { return 0 }
	if pending { return 1 }
	if known { return 2 }
	if news < 0 || news >= 20 || queued < 0 || queued >= 20 { return 4 }
	return 3
}

// 0 idle, 1 keep the existing deadline, 2 schedule fresh errors,
// 3 schedule counts. New messages supersede a count-only timer.
pub fn collector_timer(connected bool, fresh bool, new_timer bool, count_timer bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !connected
		(result == 1) == (connected && (new_timer || (count_timer && !fresh)))
		(result == 2) == (connected && fresh && !new_timer)
		(result == 3) == (connected && !fresh && !new_timer && !count_timer)
{
	if !connected { return 0 }
	if new_timer || (count_timer && !fresh) { return 1 }
	if fresh { return 2 }
	return 3
}

pub fn collector_ready(active bool, deadline i64, now i64) bool
	ensures
		result == (active && deadline > 0 && now >= deadline)
		!result || active
		!result || now >= deadline
{
	return active && deadline > 0 && now >= deadline
}
