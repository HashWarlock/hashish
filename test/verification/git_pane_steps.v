module contracts

// A caller with a free slot can acquire and release it exactly once.
// A waiter inherits a slot without increasing active work. With no more
// waiters the final release restores the earlier free capacity.
pub fn pane_permit_step(limit int, active int, waiting int, cancelled bool) bool
	ensures
		result == (!cancelled && limit >= 1 && limit <= 64 && active >= 0 && ((active < limit && waiting == 0) || (active == limit && waiting >= 0 && waiting < 3000)))
{
	action := pane_take(limit, active, waiting, cancelled)
	if action == 0 { return false }
	if action == 1 {
		return active + 1 <= limit && pane_release(active + 1, 0) == active
	}
	return pane_release(active, waiting + 1) == limit && pane_release(active, 0) == limit - 1
}

// Cancellation before a handoff removes the waiter. After a handoff,
// return the acquired permit just as for an ordinary completion.
pub fn pane_abort_step(active int, others int, granted bool) bool
	ensures
		result == (active >= 1 && active <= 64 && others >= 0 && others < 3000)
{
	if active < 1 || active > 64 || others < 0 || others >= 3000 { return false }
	action := pane_cancel(!granted, granted)
	if !granted {
		return action == 1 && pane_release(active, others + 1) == active
	}
	after := pane_release(active, others)
	return action == 2 && ((others > 0 && after == active) || (others == 0 && after == active - 1))
}
