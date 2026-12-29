module contracts

// A server publishes a whole batch of edits under a single revision.
// Only existing, explicitly editable plugins can be changed.
pub fn fixture_worker_revision(live bool, expected int, current int, count int,
	registered bool, unique bool) int
	ensures
		result == 0 || result > current
		(result > 0) == (live && registered && unique && current >= 1 && current < 2147483647
			&& current == expected && count > 0 && count <= 64)
		result == 0 || result == expected + 1
		expected == current || result == 0
{
	if !live || !registered || !unique || current != expected { return 0 }
	if current < 1 || current >= 2147483647 || count < 1 || count > 64 { return 0 }
	return current + 1
}

// Refuse a hot reload if the old worker still owes a receipt. Reopening
// pending work reuses the exact factories that originally took it.
// 0 refuse, 1 select the server snapshot, 2 re-create the prior snapshot.
pub fn fixture_worker_source(live bool, idle bool, opening bool, prior bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (live && idle)
		(result == 2) == (live && !idle && opening && prior)
		idle || opening || result == 0
		prior || result != 2
{
	if !live { return 0 }
	if idle { return 1 }
	if !opening || !prior { return 0 }
	return 2
}

// A staged object must still belong to this live server when published.
// Only a pinned replay is allowed to install an earlier revision.
pub fn fixture_worker_publish(live bool, closing bool, restarting bool, opening bool,
	pinned bool, staged int, current int) bool
	ensures
		result == (live && !closing && (opening || !restarting) && staged > 0
			&& staged <= current && ((!pinned && staged == current) || (opening && pinned)))
		!result || (!closing && live && staged > 0 && staged <= current)
		!result || staged == current || (pinned && opening)
		!result || !restarting || opening
{
	if !live || closing || (restarting && !opening) || staged < 1 || staged > current {
		return false
	}
	if pinned { return opening }
	return staged == current
}

pub fn fixture_worker_actions(declared int, supplied int, exact bool) bool
	ensures
		result == (declared >= 0 && declared <= 32 && supplied == declared && exact)
		!result || (supplied >= 0 && supplied <= 32)
		supplied == declared || !result
{
	return declared >= 0 && declared <= 32 && supplied == declared && exact
}
