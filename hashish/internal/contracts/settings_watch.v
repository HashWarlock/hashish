module contracts

// One token per read. Results that arrive after cancellation, replacement
// or a watch reset must not become known, even when names coincide.
pub fn settings_accept(live bool, pending i64, token i64, current bool) bool
	ensures
		result == (live && current && pending > 0 && token == pending)
		token > 0 || !result
{
	return live && current && pending > 0 && token == pending
}

// Both the follower instance and its current grant must still match.
pub fn settings_deliver(registered i64, addressed i64, subscribed bool, allowed bool,
	known bool, unavailable bool) bool
	ensures
		result == (registered > 0 && registered == addressed && subscribed && allowed && known && !unavailable)
		!result || (allowed && !unavailable && addressed > 0)
{
	return registered > 0 && registered == addressed && subscribed && allowed && known && !unavailable
}

// -1 stops the watch, 0 does nothing, 1 retries the initial setup,
// 2 withdraws known values while keeping the live watcher for recovery.
pub fn settings_failure(current bool, skipped bool, installed bool, read_failed bool,
	retried bool, unread bool) int
	ensures
		result >= -1 && result <= 2
		(result == -1) == (current && (skipped || (retried && !(installed && read_failed))))
		(result == 1) == (current && !skipped && !(installed && read_failed) && !retried)
		(result == 2) == (current && !skipped && installed && read_failed && !unread)
		current || result == 0
{
	if !current { return 0 }
	if skipped { return -1 }
	if installed && read_failed {
		if unread { return 0 }
		return 2
	}
	if retried { return -1 }
	return 1
}

// A change during two consecutive reads of the same file may be the
// startup script's own write. A newly discovered file always needs a read.
pub fn settings_verify(before bool, after bool, changed bool, previous bool) bool
	ensures
		result == (after && (!before || (changed && !previous)))
		!result || after
{
	return after && (!before || (changed && !previous))
}

// A helper has sixty seconds to report activity. File events instead
// wait for a quiet half second. Neither needs a periodic timer.
pub fn settings_due(start i64, now i64, registry bool) bool
	ensures
		!result || (start >= 0 && now >= start)
		(result && registry) == (registry && start >= 0 && now >= start && now - start >= 60000)
		(result && !registry) == (!registry && start >= 0 && now >= start && now - start >= 500)
{
	if start < 0 || now < start { return false }
	if registry { return now - start >= 60000 }
	return now - start >= 500
}

// Check the remaining budget of one output pipe before appending bytes.
// Subtract only after checking both bounds, including on invalid input.
pub fn settings_fits(limit int, used int, amount int) bool
	ensures
		result == (limit >= 0 && limit <= 16777216 && used >= 0 && used <= limit
			&& amount >= 0 && amount <= limit && used + amount <= limit)
		!result || (used <= limit && amount <= limit)
{
	if limit < 0 || limit > 16777216 || used < 0 || used > limit || amount < 0 { return false }
	return amount <= limit - used
}
