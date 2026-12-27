module contracts

// A successful fork prevents immediate cleanup on close. The process can
// still release its reference after close, but another fork is excluded.
pub fn worker_base_close_step(live int) bool
	ensures
		result == (live >= 0 && live < 256)
{
	next := worker_base_count(live, false, true)
	if next == -1 { return false }
	if worker_base_cleanup(next, true, true) { return false }
	if worker_base_count(next, true, true) != -1 { return false }
	after := worker_base_count(next, true, false)
	return after == live && worker_base_cleanup(after, true, true) == (live == 0)
}

// An external cleaner can remove a cached entry. A successful restoration
// never coexists with a live child. A bad path cannot be used for recovery.
pub fn worker_base_restore_step(live int, trusted bool) bool
	ensures
		result == (live == 1 && trusted)
{
	after := worker_base_count(live, false, false)
	return worker_base_stage(after, trusted, false) == 1
}
