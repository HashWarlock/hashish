module contracts

// The guard is evaluated under the writer lock. A lost lease, changed
// request, failed second append or replay cannot release a follow-up.
pub fn publish_reset_step(before int, queued int, pending bool, answer bool, tools bool, lost bool,
	owner bool, running bool, matching bool, live bool, same_request bool, committed bool,
	replay bool) int
	ensures
		result == 0 || (result == before + 2 && result > queued && queued > 1)
		result == 0 || (owner && running && matching && live && same_request && committed && !replay)
		(result > 0) == (pending && answer != tools && !lost && owner && running && matching
			&& live && same_request && committed && !replay && queued > 1 && queued <= before
			&& before <= 2147483645)
{
	state := reset_boundary(pending, answer, tools, lost)
	fence := durable_settle(owner, running, matching, live)
	next := reset_revision(before, queued, state, fence && same_request)
	if !committed || replay { return 0 }
	return next
}

// A post-tools reset prevents another provider invocation in the old
// range. An answer already committed stays answered in that range.
pub fn release_reset_step(pending bool, answer bool, tools bool, lost bool,
	matching bool, handoff bool, current bool, count int, user bool, local bool) bool
	ensures
		result == (pending && !lost && answer != tools && matching && current
			&& ((!handoff && count == 0) || (handoff && count == 1 && user && local)))
		!result || (count >= 0 && count <= 1)
{
	state := reset_boundary(pending, answer, tools, lost)
	valid := reset_predecessor(matching, answer, state == 1, tools, state == 2)
	return valid && reset_input(handoff, current, count, user, local)
}
