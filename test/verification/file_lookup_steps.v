module contracts

pub fn lookup_boundary_step(completion bool, scanned int, elapsed i64, cancelled bool) bool
	ensures
		result
{
	left := lookup_remaining(completion, scanned)
	state := lookup_state(true, cancelled, elapsed, left)
	return (!cancelled || state == 0) && (state != 1 || (scanned >= 0
		&& scanned < 20000 && (!completion || scanned < 5000) && elapsed < 2000))
		&& (state != 2 || (elapsed >= 2000 || scanned == 20000
			|| (completion && scanned == 5000)))
}

pub fn lookup_downgrade_step(original i64, fresh i64, member bool, cancelled bool, count int) bool
	ensures
		result
{
	state := lookup_state(true, false, 2000, 1)
	release := lookup_release(true, member, true, original, fresh, cancelled, count)
	return state == 2 && (!release || (member && !cancelled && original == fresh
		&& original > 0 && count >= 0 && count <= 20))
}

pub fn lookup_score_step(first int, second int, third int) bool
	ensures
		result
{
	a := lookup_score(first, 100)
	b := lookup_score(second, a)
	c := lookup_score(third, b)
	return a >= b && b >= c && c >= 0 && (c == 0 || (a > 0 && b > 0))
}

pub fn lookup_index_step(completion bool, entries int, links int, truncated bool, unsupported bool) bool
	ensures
		result
{
	requested := lookup_remaining(completion, 0)
	if !lookup_index(completion, requested, entries, links, truncated, unsupported) { return true }
	return entries >= 0 && links >= 0 && entries + links <= requested
		&& (links == 0 || completion) && (!unsupported || (!truncated && entries + links == 0))
}

pub fn lookup_link_step(placed bool, file bool, folder bool, folders_only bool,
	allowed bool, same bool, original i64, target i64, fresh i64, cancelled bool) bool
	ensures
		result
{
	candidate := lookup_resolved(placed, file, folder, folders_only)
	if !workspace_release(candidate, allowed, same, original, target) { return true }
	return !lookup_release(true, allowed, same, original, fresh, cancelled, 1)
		|| (allowed && same && placed && (folder || (file && !folders_only))
			&& original == target && target == fresh && !cancelled)
}
