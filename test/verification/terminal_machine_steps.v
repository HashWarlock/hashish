module contracts

fn kept_read_only(epoch i64, expires i64, now i64) bool
	ensures
		result
{
	return !kept_grant(true, true, false, true, false, now, expires, epoch)
		&& !kept_grant(true, true, true, false, true, now, expires, epoch)
}

fn kept_worker(epoch i64, expires i64, now i64) bool
	ensures
		result
{
	return !kept_grant(false, true, true, true, true, now, expires, epoch)
}

fn kept_stale(before i64, after i64, now i64, expires i64) bool
	ensures
		result
{
	if before == after { return true }
	return !kept_current(true, true, before, after, 0, now, expires)
}

fn kept_deadline(epoch i64, expires i64) bool
	ensures
		result
{
	return !kept_current(true, true, epoch, epoch, 0, expires, expires)
}

fn kept_in_flight(now i64, due i64) bool
	ensures
		result
{
	return kept_poll(true, true, 1, now, due, true) < 0 && kept_poll(true, false, 0, now, due, true) < 0
}

fn kept_timer(now i64) bool
	ensures
		result
{
	due := kept_next(now)
	if due < 0 { return true }
	return kept_poll(true, false, 1, now, due, false) == 0 && kept_poll(true, false, 1, due, due, false) == 1
		&& kept_poll(true, false, 1, now, due, true) == 1
}

fn kept_healed(changed bool) bool
	ensures
		result
{
	return kept_update(true, false, false, changed) < 0 && kept_update(false, false, true, changed) == 1
}

fn kept_wrong_id(n i64, j i64, total i64, id i64, other i64) bool
	ensures
		result
{
	if id == other { return true }
	return !kept_frame(n, j, total, id, other)
}

fn kept_truncated(n i64, j i64, total i64, id i64) bool
	ensures
		result
{
	if total >= n { return true }
	return !kept_frame(n, j, total, id, id)
}

fn kept_wrong_owner(registered bool, same bool) bool
	ensures
		result
{
	return kept_match(registered, same, false, true) < 0 && kept_match(registered, same, true, false) < 0
}

fn kept_no_repeat(matches int) bool
	ensures
		result
{
	return !kept_adopt(true, true, false, matches, true, true) && !kept_adopt(true, false, true, matches, true, true)
}

fn kept_ambiguous(matches int) bool
	ensures
		result
{
	if matches == 1 { return true }
	return !kept_adopt(true, true, true, matches, true, true)
}

fn kept_unknown_close(closed bool, absent bool, rejected bool) bool
	ensures
		result
{
	return kept_outcome(false, closed, absent, rejected) < 0 && kept_outcome(true, true, true, rejected) < 0
}

fn kept_missing_close() bool
	ensures
		result
{
	return kept_outcome(true, false, true, false) == 1 && kept_outcome(true, false, false, true) == 0
}

fn kept_gap(requested i64, start i64, end i64) bool
	ensures
		result
{
	if start <= requested { return true }
	return !kept_start(requested, start, 0, end)
}

fn kept_bounded(delay int) bool
	ensures
		result
{
	a := kept_retry(delay)
	return kept_retry(a) >= a && kept_retry(a) <= 30000
}

fn kept_interrupted_before_attach() bool
	ensures
		result
{
	return !kept_missing(false, false, true) && kept_missing(false, true, false)
		&& kept_missing(true, false, true) && !kept_missing(true, true, false)
}

fn kept_unknown_failure(attached bool) bool
	ensures
		result
{
	return !kept_missing(attached, true, true) && !kept_missing(attached, false, false)
}
