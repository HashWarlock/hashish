module contracts

fn display_drop_late(previous i64, next i64, full bool) bool
	ensures
		result
{
	if next > previous { return true }
	return !display_accept(true, previous, next, full)
}

fn display_stop(previous i64, next i64) bool
	ensures
		result
{
	return !display_accept(false, previous, next, true)
		&& display_ready(false, previous, next, 0) < 0
		&& display_deadline(false, previous, next, true) < 0
}

fn display_resume(previous i64, next i64) bool
	ensures
		result
{
	if previous < 0 || next <= previous || next > 9007199254740991 { return true }
	if previous > 0 && next - previous == 1 { return true }
	return !display_accept(true, previous, next, false) && display_accept(true, previous, next, true)
}

fn display_hold_bounds(at i64) bool
	ensures
		result
{
	if at < 0 || at > 9007199254725991 { return true }
	until := display_deadline(true, 0, at, true)
	return display_ready(true, at, at + 14999, until) == 0
		&& display_ready(true, at, at + 15000, until) == 1
		&& display_ready(true, at, at, display_deadline(true, at, at, false)) == 1
}

fn display_renew(at i64, delta i64) bool
	ensures
		result
{
	if at < 0 || at > 9007199254710991 || delta <= 0 || delta >= 15000 { return true }
	next := display_deadline(true, at, at + delta, true)
	return display_ready(true, at + delta, at + 15000, next) == 0
}

fn display_keep_boxes(wrap bool) bool
	ensures
		result
{
	return display_row(true, true, true, wrap) < 2 && display_row(true, false, true, wrap) == 2
		&& display_row(false, true, true, wrap) == 2 && display_row(true, true, false, wrap) == 2
}

fn display_pair(width int) bool
	ensures
		result
{
	if display_span(false, width, false) != 2 { return true }
	return display_span(true, 0, true) == 0 && display_span(true, width, false) < 0
		&& display_span(false, width, true) < 0
}

fn display_limit(used int) bool
	ensures
		result
{
	if used < 0 || used > 8388608 { return true }
	return display_budget(used, used, 8388608) == 8388608 && display_budget(8388608, 0, 1) < 0
		&& display_budget(used, used, 0) == 0
}

fn display_limits(n int) bool
	ensures
		result
{
	return display_size(n, true) >= 10 && display_size(n, false) >= 3 && display_size(n, true) <= 1000
}

fn display_retired(listed bool, same bool) bool
	ensures
		result
{
	return !display_replace(true, true, listed, true, same)
		&& !display_replace(false, false, listed, true, same)
		&& !display_replace(false, true, false, true, same)
		&& !display_replace(false, true, listed, false, same)
		&& !display_replace(false, true, listed, true, false)
}

fn display_final_copy(wrap bool) bool
	ensures
		result
{
	return display_join(wrap, true) == 0 && display_join(wrap, false) > 0
}
