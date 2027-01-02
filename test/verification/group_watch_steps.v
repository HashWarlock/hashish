module contracts

fn watch_worker_write(live bool, managed bool, admin bool, signed bool, action int, offered bool) bool
	ensures
		!result || (live && managed && admin && signed)
		!result || (action > 0 && action < 4)
		!result || action != 1 || offered
{
	manager := watch_worker(live, managed, admin)
	return group_edit(action, watch_action(true, signed, live, action), manager, offered, true)
}

fn watch_lost_access(signed bool, queued int) bool
	ensures
		!result
{
	page := group_observation(true, signed, false, true, false)
	event := watch_event(true, signed, true, queued)
	return watch_row(page != 0, true, true) || event == 1
}

fn watch_lost_then_restored(queued int) int
	ensures
		result == 0 || result == 2
		(result == 2) == (queued >= 0 && queued < 127)
{
	if watch_event(true, true, true, queued) != 2 { return 0 }
	return watch_event(true, true, true, queued + 1)
}

fn watch_detached(signed bool, changed bool, queued int) bool
	ensures
		!result
{
	return watch_event(false, signed, changed, queued) != 0
}

fn watch_unrelated_leaf(caller bool, target bool) bool
	ensures
		!result
{
	touch := watch_meeting(caller, target, false, false)
	return watch_refresh(false, false, touch, false)
}

fn watch_membership_revoked(signed bool, queued int) bool
	ensures
		!result
{
	changed := watch_refresh(false, true, false, false)
	return watch_event(true, signed, changed, queued) == 1
}
