module contracts

// Pi's Things sheet, title and Settings decisions (MIT, docs/vroom/PI-LICENSE).
// The same functions are compiled into the browser's V WebAssembly module.
// 0 closed, 1 desktop modal, 2 phone sheet, 3 anchored popover.
// A picker opened as a sheet keeps its place. A popover cannot migrate.
pub fn sheet_form(picker bool, anchored bool, phone bool, previous int) int
	ensures
		result >= 0 && result <= 3
		!picker || !phone || previous != 3 || result == 0
		!picker || phone || (previous != 1 && previous != 2) || result == 1
		!picker || phone || previous == 1 || previous == 2 || result == 3
		!picker || !phone || previous == 3 || result == 2
		picker || !anchored || result == 3
		picker || anchored || !phone || result == 2
		picker || anchored || phone || result == 1
{
	if picker {
		if !phone && (previous == 1 || previous == 2) { return 1 }
		if phone && previous == 3 { return 0 }
		if phone { return 2 }
		return 3
	}
	if anchored { return 3 }
	if phone { return 2 }
	return 1
}

// 1 Escape, 2 Cancel, 3 outside, 4 Back. 0 ignore, 1 stop editing,
// 2 close normally, 3 close and cancel the pending context.
pub fn sheet_dismiss(reason int, top bool, editing bool, only bool, pending bool) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == (top && reason == 4 && pending)
		(result == 1) == (top && !pending && reason == 1 && editing && !only)
		!pending || reason == 4 || result == 0
		top || result == 0
		reason < 1 || reason > 4 || !top || pending || result > 0
{
	if !top || reason < 1 || reason > 4 { return 0 }
	if pending {
		if reason == 4 { return 3 }
		return 0
	}
	if reason == 1 && editing && !only { return 1 }
	return 2
}

pub fn sheet_start(top bool, allowed bool, pending bool) bool
	ensures
		result == (top && allowed && !pending)
{
	return top && allowed && !pending
}

// Save on blur. 0 refuse, 1 leave the edit, 2 dispatch once.
pub fn sheet_save(active bool, editable bool, pending bool, valid bool, blank bool, same bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (active && editable && !pending && valid && !blank && !same)
		(result == 1) == (active && editable && !pending && valid && (blank || same))
{
	if !active || !editable || pending || !valid { return 0 }
	if blank || same { return 1 }
	return 2
}

// 0 drop, 1 offer retry, 2 close, 3 finish editing in place,
// 4 close and return to the workspace's Settings.
pub fn sheet_reply(current bool, allowed bool, aborted bool, ok bool, editing bool, only bool, deleting bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!current || !allowed || aborted)
		(result == 1) == (current && allowed && !aborted && !ok)
		(result == 3) == (current && allowed && !aborted && ok && editing && !only)
		(result == 4) == (current && allowed && !aborted && ok && !editing && deleting)
{
	if !current || !allowed || aborted { return 0 }
	if !ok { return 1 }
	if editing && !only { return 3 }
	if !editing && deleting { return 4 }
	return 2
}

pub fn sheet_return_focus(attached bool, disabled bool, elsewhere bool) bool
	ensures
		result == (attached && !disabled && !elsewhere)
{
	return attached && !disabled && !elsewhere
}

// Only a command handler on the topmost live overlay may receive a
// press while it is open, including a press from behind it.
pub fn sheet_dispatch(live bool, layer int, top int) bool
	ensures
		result == (live && layer > 0 && layer == top)
{
	return live && layer > 0 && layer == top
}

pub fn settings_change(here bool, fixed bool, kept bool, places bool, move bool, face bool, requested bool) bool
	ensures
		result == (here && !fixed && !kept && places && move && face && requested)
{
	return here && !fixed && !kept && places && move && face && requested
}

pub fn settings_move(change bool, admitted bool, share bool) bool
	ensures
		result == (change && admitted && share)
{
	return change && admitted && share
}

pub fn settings_rename(here bool, fixed bool, admitted bool, rename bool, own_title bool) bool
	ensures
		result == (here && !fixed && admitted && rename && own_title)
{
	return here && !fixed && admitted && rename && own_title
}

pub fn settings_opener(here bool, fixed bool, admitted bool, requested bool, choices bool) bool
	ensures
		result == (here && !fixed && admitted && requested && choices)
{
	return here && !fixed && admitted && requested && choices
}
