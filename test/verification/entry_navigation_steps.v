module contracts

// A second Back before enough content has arrived must retain the target.
// A late observer may only settle the same pending restore.
fn entry_interrupted_navigation(whole bool, live bool, granted bool, owner bool) bool
	ensures
		result
{
	loading := entry_target(true, false, false, whole, true)
	drawn := entry_target(true, true, false, whole, true)
	settled := entry_settled(live, granted, drawn == 2, owner)
	return loading == -1 && entry_capture(true, true, true, false, 0, whole) == 0
		&& drawn == 2 && entry_capture(true, true, true, false, drawn, false) == 1
		&& settled == (live && granted && owner)
		&& !entry_settled(live, granted, false, owner)
		&& entry_target(false, true, false, whole, true) == -1
}

fn entry_whole_view_exit(saved bool) bool
	ensures
		result
{
	whole := entry_capture(true, true, true, false, 1, true)
	arrive := entry_target(true, true, false, true, saved)
	return whole == 1 && ((arrive == 2 && saved) || (arrive == 1 && !saved))
		&& entry_capture(true, true, true, false, 1, false) == 2
		&& entry_target(true, true, true, true, saved) == 1
}

fn entry_access_loss(phase int, whole bool, modal bool, same bool) bool
	ensures
		result
{
	return entry_arrival(true, false, true, same, modal) == -1
		&& entry_arrival(true, true, false, same, modal) == -1
		&& entry_capture(true, false, true, false, phase, whole) == 0
		&& entry_capture(false, true, true, false, phase, whole) == 0
		&& entry_capture(true, true, false, false, phase, whole) == 0
		&& !entry_replace(true, false, true, true, true)
		&& !entry_settled(true, false, true, true)
}

fn entry_modal_traversal(same_screen bool, same_address bool, same_page bool) bool
	ensures
		result
{
	modal := entry_modal(true, same_screen, same_address, same_page)
	move := entry_arrival(true, true, true, false, modal)
	return (move == 2) == (same_screen && !same_address && same_page)
		&& (move == 1) == !modal && entry_arrival(true, true, true, true, modal) == 0
		&& !entry_modal(false, same_screen, same_address, same_page)
}

fn entry_replacement(origin bool, path bool, query bool, phase int) bool
	ensures
		result
{
	transfer := entry_replace(true, true, origin, path, query)
	return entry_capture(true, true, true, true, phase, false) == 0
		&& transfer == (origin && path && query)
		&& entry_arrival(true, true, true, transfer, false) == if transfer { 0 } else { 1 }
}

fn entry_focus_handoff(held bool, live bool) bool
	ensures
		result
{
	debt := entry_focus(true, true, false, false, held)
	payment := entry_focus(live, true, false, true, held)
	return debt == 1 && (payment == 2) == (live && !held)
		&& (payment == 3) == (live && held) && (payment == 0) == !live
		&& entry_focus(live, true, true, true, held) == 0
		&& entry_focus(live, false, false, true, held) == 0
}


fn entry_pane_wait_and_release(follows bool, nested bool, yielded bool) bool
	ensures
		result
{
	missing := entry_pane_find(true, false, true, follows)
	found := entry_pane_find(true, true, true, follows)
	keep := entry_pane_capture(true, true, nested, found == 1, yielded)
	return missing == 0 && entry_pane_watch(true, true, missing == 0, false)
		&& (found == 2) == follows && (keep == 2) == (!nested && !follows && !yielded)
		&& (keep == 0) == nested && !entry_pane_watch(true, true, false, false)
}

fn entry_pane_anchor_handoff(at_end bool, hint bool) bool
	ensures
		result
{
	pixels := entry_pane_aim(false, false, hint, at_end)
	loading := entry_pane_aim(true, false, hint, false)
	drawn := entry_pane_aim(true, true, hint, false)
	return (pixels == 1) == at_end && (pixels == 0) == !at_end
		&& (loading == 3) == hint && (loading == 4) == !hint && drawn == 2
}

fn entry_pane_revocation(present bool, at_end bool, follows bool) bool
	ensures
		result
{
	return entry_pane_find(false, present, at_end, follows) == -1
		&& entry_pane_capture(false, present, false, true, false) == 0
		&& !entry_pane_watch(true, false, !present, present)
		&& !entry_pane_watch(false, true, !present, present)
}
