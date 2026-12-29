module contracts

// A replay of an interrupted receipt uses its accepting revision even
// if another worker has just loaded a newer implementation.
fn fixture_edit_recovery(live bool, receipt bool, opening bool, prior bool) int
	ensures
		result == 0 || result == 1 || result == 2
		(result == 1) == (live && receipt && opening && prior)
		(result == 2) == (live && !receipt)
		live || result == 0
{
	source := fixture_worker_source(live, !receipt, opening, prior)
	if source == 0 { return 0 }
	loaded := if source == 2 { 1 } else { 2 }
	if !fixture_worker_publish(live, false, opening, opening, source == 2, loaded, 2) {
		return 0
	}
	return loaded
}

// A newer publication inside an old factory invalidates the old batch.
fn fixture_edit_race(current int, live bool, closing bool, restarting bool,
	newer bool) bool
	requires
		current > 0
		current < 2147483647
	ensures
		result == (live && !closing && !restarting && !newer)
		!newer || !result
{
	next := fixture_worker_revision(true, current, current, 1, true, true)
	selected := if newer { next } else { current }
	return fixture_worker_publish(live, closing, restarting, false, false, current, selected)
}

fn fixture_edit_authority(owner bool, replay_safe bool, repeated bool, count int,
	supplied int, exact bool) bool
	ensures
		!result || (owner && replay_safe && !repeated && exact && count == supplied)
		!result || (count >= 0 && count <= 32)
{
	accepted := fixture_worker(true, owner, repeated, replay_safe, count)
	return accepted && fixture_worker_actions(count, supplied, exact)
}
