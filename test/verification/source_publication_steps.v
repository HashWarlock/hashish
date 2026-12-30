module contracts

fn publish_reissued(a i64, b i64, rev int) bool
	requires
		a != b
	ensures
		!result
{
	return publication_commit(control_authority(true, a, b), rev, rev, true, 1, 1)
}

fn publish_valid(a i64, rev int) bool
	requires
		a > 0 && rev >= 0 && rev < 2147483647
	ensures
		result
{
	return publication_commit(control_authority(true, a, a), rev, rev, true, 1, 1)
}

fn publish_revoked(a i64, rev int) bool
	ensures
		!result
{
	return publication_commit(control_authority(false, a, a), rev, rev, true, 1, 1)
}

fn publish_capture(present bool, off bool, seen bool) bool
	ensures
		result == (present && off && !seen)
{
	return publication_offer(false, present, !off, seen)
}

fn publish_late_switch(on bool, now bool) bool
	requires
		on != now
	ensures
		!result
{
	before := publication_offer(false, true, on, false)
	after := publication_offer(false, true, now, false)
	return publication_fresh(true, false, 0, 0, true, before == after)
}

fn publish_changed_folder(rev int) bool
	ensures
		!result
{
	same := publication_package(true, true, false, true, true)
	return publication_fresh(false, true, rev, rev, same, true)
}

fn publish_rollover(left int, right int) bool
	requires
		left != right
	ensures
		!result
{
	return publication_fresh(false, true, left, right, true, true)
}

fn publish_install(approved bool, same bool, offers bool) bool
	ensures
		result == (approved && same && offers)
{
	accepted := publication_package(approved, true, true, true, same)
	return publication_fresh(true, false, 0, 0, accepted, offers)
}

fn publish_unavailable(adding bool, revision int) bool
	ensures
		!result
{
	return publication_fresh(adding, adding, revision, revision, true, true)
}

fn publish_swap(a bool, b bool) bool
	ensures
		result == (a && b)
{
	return publication_candidate(a, publication_reserved(true, b, false), 1)
}

fn publish_cascade(active bool, competing int) bool
	ensures
		!result
{
	return publication_candidate(active, publication_reserved(true, true, true), competing)
}

fn publish_conflict(n int, old bool) bool
	requires
		n > 1
	ensures
		!result
{
	return publication_candidate(true, old, n)
}

fn publish_self_requirement(on bool) bool
	ensures
		!result
{
	return publication_offer(true, true, on, false)
}

fn publish_hidden_offer(approved bool) bool
	ensures
		!result
{
	requested := publication_offer(false, false, false, false)
	return publication_change(true, requested, approved, false)
}

fn publish_duplicate_switch(valid bool) bool
	ensures
		!result
{
	return publication_change(valid, true, true, true)
}

fn publish_removed_stale(request int, actual int) bool
	requires
		request != actual
	ensures
		!result
{
	return publication_removed(true, true, request, actual)
}

fn publish_stale_view(expected int, actual int, n int) bool
	requires
		actual != expected
	ensures
		!result
{
	return publication_commit(true, expected, actual, true, n, n)
}

fn publish_changed_state(rev int, total int) bool
	ensures
		!result
{
	return publication_commit(true, rev, rev, false, 1, total)
}

fn publish_empty_batch(rev int, total int) bool
	ensures
		!result
{
	return publication_commit(true, rev, rev, true, 0, total)
}

fn publish_overflow(total int) bool
	ensures
		!result
{
	return publication_commit(true, 2147483647, 2147483647, true, 1, total)
}

fn publish_batch_limit(total int) bool
	requires
		total > 256
	ensures
		!result
{
	return publication_commit(true, 1, 1, true, 1, total)
}

fn publish_conflict_cannot_commit(held bool) bool
	ensures
		!result
{
	count := if publication_candidate(true, held, 2) { 1 } else { 0 }
	return publication_commit(true, 0, 0, true, count, 1)
}
