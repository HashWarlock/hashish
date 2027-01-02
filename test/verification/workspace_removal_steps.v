module contracts

// A staged parent edge has to survive the signed commit, and a cut
// cannot later be used to clear a live line or a parent with children.
fn workspace_cut_and_clear(known bool, pi bool, matches bool, member bool, live bool, children int,
	left int, root bool) bool
	ensures
		!result || (known && matches && member && !pi && !live)
		!result || (children == 0 && left >= 1 && left <= 128)
		!result || ((left == 1) == root)
{
	if !workspace_cut(known, pi, true, matches) { return false }
	return workspace_clear(member, live, pi, children, left, root)
}

// Two descendants then their parent. No child commit announces the
// sweep. Any archived descendant is sufficient to pulse the parent.
fn workspace_finish_archive(first bool, second bool, root bool) int
	ensures
		(result == 2) == (first || second)
		result == 0 || result == 2
{
	a := workspace_archive_notice(false, first, false)
	b := workspace_archive_notice(a == 1, second, false)
	return workspace_archive_notice(b == 1, root, true)
}

// Chain a row after its fifth interrupted execution. A registration
// can wake a broadcast but only a different process can wake a sweep.
fn workspace_after_fifth(sweep bool, same bool, changed bool) int
	ensures
		(result == 0) == (same && (sweep || !changed))
		result == 0 || result == 2
		!sweep || !same || result == 0
{
	if removal_offer(false, true, 4, true, true, false) != 1 { return -1 }
	blocked := workspace_job_blocked(same, sweep, changed)
	return removal_offer(false, false, 0, true, true, blocked)
}

// The hook was present. A successful return alone is insufficient to
// settle it. Require a valid watch, lease and approval at the boundary.
fn workspace_hook_receipt(live bool, owns bool, approved bool, still_approved bool, valid bool,
	before int, running int, starts i64, now i64) bool
	ensures
		result == (live && owns && approved && still_approved && valid && before == 0 && running == 0 && starts >= 0 && now == starts)
		!result || (live && owns && approved && still_approved)
		now == starts || !result
{
	if workspace_hook(live, owns, approved, true, true, true) != 2 { return false }
	quiet := thing_call_quiet(valid, before, running, starts, now)
	return removal_outcome(live, owns, still_approved, false, quiet == 1) == 1
}

// A failed callback is retried only after a valid reservation and
// authorization check. A bad clock or delay never yields an early retry.
fn workspace_failure_due(live bool, owns bool, approved bool, previous int, now i64) i64
	ensures
		result == -1 || (live && owns && approved && now >= 0 && previous >= 0 && previous <= 60000)
		result == -1 || (result - now >= 1000 && result - now <= 60000)
		result == -1 || result > now
{
	if removal_outcome(live, owns, approved, true, false) != 2 { return -1 }
	delay := thing_retry_delay(previous)
	if delay == 0 { return -1 }
	return thing_retry_time(now, delay)
}
