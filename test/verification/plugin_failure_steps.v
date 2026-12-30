module contracts

fn plugin_error_revoked(active bool, person bool, n i64) bool
	ensures
		!result
{
	return failure_owner(active, person, false, n, n)
}

fn plugin_error_not_person(n i64) bool
	ensures
		!result
{
	return failure_owner(true, false, true, n, n)
}

fn plugin_error_stopped(n i64) bool
	ensures
		!result
{
	return failure_owner(false, true, true, n, n)
}

fn plugin_error_reissued(old i64, fresh i64) bool
	ensures
		old == fresh || !result
{
	return failure_owner(true, true, true, old, fresh)
}

fn plugin_error_allowed(n i64) bool
	ensures
		result == (n > 0)
{
	return failure_owner(true, true, true, n, n)
}

fn plugin_error_before_build(served bool) bool
	ensures
		result
{
	return failure_accept(false, served, false)
}

fn plugin_error_drop_late(duplicate bool) bool
	ensures
		!result
{
	return failure_accept(true, false, duplicate)
}

fn plugin_error_duplicate(served bool, started bool) bool
	ensures
		!result
{
	return failure_accept(started, served, true)
}

fn plugin_error_remove(present bool) bool
	ensures
		!result
{
	return failure_retain(false, present, false, false, true)
}

fn plugin_error_changed(present bool) bool
	ensures
		!result
{
	return failure_retain(false, present, false, true, false)
}

fn plugin_error_shadow(failed bool) bool
	ensures
		result == !failed
{
	return failure_visible(failure_retain(false, true, false, false, false), failed)
}

fn plugin_error_removed_on_first(served bool) bool
	ensures
		result == served
{
	return failure_retain(true, served, false, false, false)
}

fn plugin_error_lower_worker(op int, prior i64, next i64, same bool, last bool) int
	ensures
		prior <= next || result == 0
{
	return failure_worker(op, prior, next, same, last)
}

fn plugin_error_late_exit(prior i64, next i64) int
	ensures
		prior == next || result == 0
{
	return failure_worker(4, prior, next, false, true)
}

fn plugin_error_silent_ready(same bool) int
	ensures
		(result == 1) == same
{
	return failure_worker(1, 1, 2, same, true)
}

fn plugin_error_move_ready(same bool) int
	ensures
		result == 2
{
	return failure_worker(1, 1, 2, same, false)
}

fn plugin_error_skip(same bool) int
	ensures
		(result == 3) == !same
{
	return failure_worker(3, 1, 1, same, true)
}

fn plugin_error_reloaded(last bool) int
	ensures
		result == 3
{
	return failure_worker(2, 1, 1, false, last)
}

fn plugin_error_saturated() i64
	ensures
		result == -1
{
	return failure_revision(9007199254740991, true)
}

fn plugin_error_unchanged(n i64) i64
	ensures
		result == -1 || result == n
{
	return failure_revision(n, false)
}

fn plugin_error_old_script(approved bool) int
	ensures
		(result == 1) == approved
{
	return failure_script(true, true, true, approved, false)
}

fn plugin_error_no_fallback(approved bool) int
	ensures
		result == 0
{
	return failure_script(false, true, true, approved, false)
}

fn plugin_error_unloaded(failed bool, same bool) int
	ensures
		result == 4
{
	return failure_script(true, true, failed, false, same)
}

fn plugin_error_hot_replace(same bool) int
	ensures
		(result == 3) == !same
{
	return failure_script(true, true, false, true, same)
}

fn plugin_error_no_loop(n int) bool
	ensures
		n < 2 || !result
{
	return failure_attempt(true, true, false, true, n)
}

fn plugin_error_one_retry(first bool) bool
	ensures
		result == first
{
	return failure_attempt(true, true, false, first, 1)
}

fn plugin_error_mounted(first bool, n int) bool
	ensures
		!result
{
	return failure_attempt(true, true, true, first, n)
}

fn plugin_error_no_access(first bool, n int) bool
	ensures
		!result
{
	return failure_attempt(true, false, false, first, n)
}

fn plugin_error_full(extra int) bool
	ensures
		result == (extra == 0)
{
	return failure_budget(128, extra, 128)
}
