module contracts

// A failed update never consumes a revision. A later successful retry
// publishes exactly once and an earlier proposal cannot replace it.
pub fn rollout_retry_step(previous int, rooms int, ready int, permitted bool) bool
	ensures
		result == (previous > 0 && previous < 2147483647 && rooms >= 1 && rooms <= 8 &&
			(ready != rooms || !permitted))
{
	if previous <= 0 || !rollout_begin(previous, previous, 0, false, false) { return false }
	failed := rollout_revision(previous, rooms, ready, permitted, false, false)
	if failed != -1 { return false }
	retry := rollout_revision(previous, rooms, rooms, true, false, false)
	return retry > previous && !rollout_begin(retry, previous, 0, false, false)
}

// Neither a pending call nor a pending update may lose its address.
// After closing, a late update cannot publish even with all approvals.
pub fn rollout_close_step(previous int, rooms int, live int, writing bool) bool
	ensures
		result == (writing || live != 0)
{
	if rollout_drain(true, live, writing, false) { return false }
	if rollout_revision(previous, rooms, rooms, true, true, false) != -1 { return false }
	return rollout_drain(true, 0, false, false) && !rollout_drain(true, 0, false, true)
}

pub fn rollout_delivery_step(revision int, count int, shipped bool, built bool,
	host_failed bool, plugin_failed bool, allowed bool) bool
	ensures
		result == (revision >= 0 && revision < 2147483647 && count > 0 && count <= 8 &&
			shipped && built && !host_failed && !plugin_failed && allowed)
{
	all := rollout_delivered(shipped, built, host_failed, plugin_failed)
	next := rollout_revision(revision, count, count, all && allowed, false, false)
	return next > 0 && next > revision
}

// A call cannot overlap the writer, and a writer cannot replace the
// version that owns a pending call. An identical retry keeps the revision.
pub fn rollout_repeat_step(revision int, rooms int, index int) bool
	ensures
		result == (revision >= 1 && revision < 2147483647 && rooms > 0 && rooms <= 8 &&
			index >= 0 && index < rooms)
{
	if !rollout_call(revision, rooms, index, false, false, false) { return false }
	if rollout_begin(revision, revision, 1, false, false) { return false }
	if rollout_call(revision, rooms, index, false, true, false) { return false }
	return rollout_revision(revision, rooms, rooms, true, false, true) == revision
}

// Neither a second room nor a fresh grant can mask earlier expiry.
// The running minimum summarizes every preceding room.
pub fn rollout_grants_step(start i64, end i64, prior i64, original i64, fresh i64) bool
	ensures
		result == (start > 0 && end >= start && end < prior && end < original && end < fresh)
{
	last := rollout_expiry(prior, original, fresh)
	allowed := plugin_publish(start, end, last, last, false)
	return rollout_revision(1, 2, 2, allowed, false, false) == 2
}

// A valid image and a local owner cannot override an explicit allowlist.
pub fn rollout_origin_step(valid bool, folder bool, owner bool, listed bool, matched bool,
	delivered bool) bool
	ensures
		result == (delivered && valid && ((listed && matched) ||
			(!listed && (!folder || owner))))
{
	permitted := plugin_origin(valid, folder, owner, listed, matched)
	return rollout_revision(0, 1, 1, delivered && permitted, false, false) == 1
}
