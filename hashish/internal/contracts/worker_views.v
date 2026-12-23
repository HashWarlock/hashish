module contracts

// The launcher enables the endpoint locally. A view can only hold its own
// address. No browser action can terminate another view's worker.
pub fn worker_view_route(action string, fields int, args int, product bool, room bool, view bool) bool
	ensures
		result == (fields == 3 && args == 3 && product && room && view
			&& (action == 'attach' || action == 'renew' || action == 'release' || action == 'retry'))
{
	if fields != 3 || args != 3 || !product || !room || !view { return false }
	return action == 'attach' || action == 'renew' || action == 'release' || action == 'retry'
}

// 0 denies, 1 adds one hold, 2 refreshes without changing the count,
// 3 releases idempotently, 4 retries and 5 reports an expired view.
pub fn worker_view_action(action string, known bool, matches bool, count int) int
	ensures
		result >= 0 && result <= 5
		(result == 1) == (action == 'attach' && !known && count >= 0 && count < 256)
		(result == 2) == ((action == 'renew' || action == 'attach') && known && matches)
		(result == 3) == (action == 'release' && (!known || matches))
		(result == 4) == (action == 'retry' && known && matches)
		(result == 5) == (!known && (action == 'renew' || action == 'retry'))
		!known || matches || result == 0
{
	if known && !matches { return 0 }
	if action == 'release' { return 3 }
	if action == 'attach' {
		if known { return 2 }
		if count >= 0 && count < 256 { return 1 }
		return 0
	}
	if action != 'renew' && action != 'retry' { return 0 }
	if !known { return 5 }
	if action == 'retry' { return 4 }
	return 2
}

// Times are monotonic offsets local to the map process. Fail closed on
// an invalid clock and avoid adding a deadline to an unbounded offset.
pub fn worker_view_expired(since i64, now i64) bool
	ensures
		result == (since < 0 || now < since || now - since >= 35000)
{
	if since < 0 || now < since { return true }
	return now - since >= 35000
}
