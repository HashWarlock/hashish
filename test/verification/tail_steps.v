module contracts

// Append current entries only beyond the latest inherited cutoff. A
// discarded draft cannot change the previous view. Zero means rebuild.
pub fn published_tail_step(tail i64, fence i64, entry i64, applied bool, valid bool) i64
	requires
		tail > 0
		fence >= tail
	ensures
		applied || result == tail
		!applied || entry > fence || result == 0
		!applied || valid || result == 0
		!applied || !valid || entry <= fence || result == entry
		result == 0 || result >= tail
{
	effect := tail_update(true, applied, fence, entry, valid)
	if effect == 0 { return tail }
	if effect < 0 { return 0 }
	return context_tail(true, entry, 0, false)
}

// An older lookup may use the current marker when it falls in range,
// otherwise it may fetch an older one but cannot overwrite the cache.
pub fn historical_marker_step(tail i64, latest_marker i64, at i64, visible bool) int
	requires
		tail > 0
		latest_marker >= 0
		latest_marker <= tail
		at > 0
		at < tail
	ensures
		(result == -1) == !visible
		(result == 1) == (visible && latest_marker <= at)
		(result == 0) == (visible && latest_marker > at)
{
	cut := context_tail(false, tail, at, visible)
	if cut < 0 { return -1 }
	if tail_marker_hit(latest_marker, cut) { return 1 }
	if tail_marker_keep(tail, cut) { return 2 }
	return 0
}
