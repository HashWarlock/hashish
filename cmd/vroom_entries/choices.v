module main

// Pi Chrome entry-scroll.ts (MIT, docs/vroom/PI-LICENSE). Entry IDs and
// addresses never enter Wasm. The host reports comparisons and live access.
// Phase 0 loads, 1 is drawn and 2 waits for content to reach a saved point.
// 0 saves nothing, 1 saves inner panes only, 2 includes the main position.
pub fn entry_capture(live bool, granted bool, current bool, replacing bool, phase int, whole bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 2
// verify 		(result > 0) == (live && granted && current && !replacing && (phase == 1 || phase == 2))
// verify 		(result == 2) == (live && granted && current && !replacing && phase == 1 && !whole)
{
	if !live { return 0 }
	if !granted { return 0 }
	if !current { return 0 }
	if replacing { return 0 }
	if phase == 2 { return 1 }
	if phase != 1 { return 0 }
	if whole { return 1 }
	return 2
}

// Preserve an entry across a replacement of its route piece only. Compare
// the decoded path up to '-' and every query pair, including their order.
pub fn entry_replace(live bool, granted bool, same_origin bool, paths bool, query bool) bool
// verify 	ensures
// verify 		result == (live && granted && same_origin && paths && query)
{
	if !live { return false }
	if !granted { return false }
	if !same_origin { return false }
	if !paths { return false }
	return query
}

// An open, close or change of just the modal route does not constitute
// another visit. A second visit at the same address is a new arrival.
pub fn entry_modal(screen bool, same_screen bool, same_address bool, same_page bool) bool
// verify 	ensures
// verify 		result == (screen && same_screen && !same_address && same_page)
{
	if !screen { return false }
	if !same_screen { return false }
	if same_address { return false }
	return same_page
}

// -1 retires the owner, 0 keeps the current arrival, 1 begins a visit,
// 2 transfers the current arrival and focus decision across a modal route.
pub fn entry_arrival(live bool, granted bool, valid bool, same bool, modal bool) int
// verify 	ensures
// verify 		result >= -1 && result <= 2
// verify 		(result == -1) == (!live || !granted || !valid)
// verify 		(result == 0) == (live && granted && valid && same)
// verify 		(result == 1) == (live && granted && valid && !same && !modal)
// verify 		(result == 2) == (live && granted && valid && !same && modal)
{
	if !live { return -1 }
	if !granted { return -1 }
	if !valid { return -1 }
	if same { return 0 }
	if modal { return 2 }
	return 1
}

// A pending destination survives an incomplete draw. Do not overwrite
// the target with the clamped value when a short page is left early.
// -1 wait or keep, 0 preserve, 1 start at the origin, 2 restore.
pub fn entry_target(first bool, ready bool, whole bool, was_whole bool, saved bool) int
// verify 	ensures
// verify 		result >= -1 && result <= 2
// verify 		(result == -1) == (!first || !ready)
// verify 		(result == 2) == (first && ready && !whole && saved)
// verify 		(result == 1) == (first && ready && was_whole && (whole || !saved))
{
	if !first { return -1 }
	if !ready { return -1 }
	if !whole {
		if saved { return 2 }
	}
	if was_whole { return 1 }
	return 0
}

// 0 defer the decision, 1 owe focus until the document regains it,
// 2 take focus, 3 leave the user's existing focus alone.
pub fn entry_focus(live bool, main_view bool, decided bool, active bool, held bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 3
// verify 		(result == 0) == (!live || !main_view || decided)
// verify 		(result == 1) == (live && main_view && !decided && !active)
// verify 		(result == 2) == (live && main_view && !decided && active && !held)
// verify 		(result == 3) == (live && main_view && !decided && active && held)
{
	if !live { return 0 }
	if !main_view { return 0 }
	if decided { return 0 }
	if !active { return 1 }
	if held { return 3 }
	return 2
}

// Ignore a late observer from another restore, including a detached view.
pub fn entry_settled(live bool, granted bool, waiting bool, owner bool) bool
// verify 	ensures
// verify 		result == (live && granted && waiting && owner)
{
	if !live { return false }
	if !granted { return false }
	if !waiting { return false }
	return owner
}

// Pi Chrome scrollers.ts. Only outermost scrolled panes are captured.
// 0 omit, 1 measure now, 2 retain the still-pending target.
pub fn entry_pane_capture(granted bool, inside bool, nested bool, waiting bool, yielded bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 2
// verify 		(result == 0) == (!granted || !inside || nested)
// verify 		(result == 2) == (granted && inside && !nested && waiting && !yielded)
{
	if !granted { return 0 }
	if !inside { return 0 }
	if nested { return 0 }
	if waiting {
		if !yielded { return 2 }
	}
	return 1
}

// -1 drop, 0 keep looking, 1 restore, 2 let a following pane own its end.
pub fn entry_pane_find(granted bool, present bool, at_end bool, follows bool) int
// verify 	ensures
// verify 		result >= -1 && result <= 2
// verify 		(result == -1) == !granted
// verify 		(result == 0) == (granted && !present)
// verify 		(result == 2) == (granted && present && at_end && follows)
{
	if !granted { return -1 }
	if !present { return 0 }
	if at_end && follows { return 2 }
	return 1
}

// 0 exact pixels, 1 end, 2 visible row, 3 list estimate, 4 temporary pixels.
// A hint cannot displace a visible anchor or index an empty set of rows.
pub fn entry_pane_aim(anchors bool, visible bool, hint bool, at_end bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 4
// verify 		(result == 0) == (!anchors && !at_end)
// verify 		(result == 1) == (!anchors && at_end)
// verify 		(result == 2) == (anchors && visible)
// verify 		(result == 3) == (anchors && !visible && hint)
// verify 		(result == 4) == (anchors && !visible && !hint)
{
	if !anchors {
		if at_end { return 1 }
		return 0
	}
	if visible { return 2 }
	if hint { return 3 }
	return 4
}

pub fn entry_pane_watch(live bool, granted bool, searching bool, waiting bool) bool
// verify 	ensures
// verify 		result == (live && granted && (searching || waiting))
{
	if !live { return false }
	if !granted { return false }
	return searching || waiting
}
