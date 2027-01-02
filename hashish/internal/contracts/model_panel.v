module contracts

// Rows change independently. Submitting a make form (the final slot)
// fixes its choices until refusal or replacement of the form.
pub fn model_panel_ready(access bool, read_only bool, form bool, submit int, row int) bool
	ensures
		result == (access && !read_only && (row == 0 || row == 3) &&
			(!form || submit == 0 || submit == 3))
		!result || (access && !read_only && row != 1 && row != 2)
		!result || !form || submit != 4
{
	if !access || read_only || (row != 0 && row != 3) { return false }
	return !form || submit == 0 || submit == 3
}

// States 0 idle, 1 queued, 2 applying, 3 refused, 4 made.
// Actions 1 queue, 2 claim, 3 settle success, 4 refuse or cancel.
// A stale handle must never settle a retry of the same switch.
pub fn model_panel_step(state int, action int, current bool, form bool) int
	ensures
		result >= -1 && result <= 4
		!current || result != 2 || (state == 1 && action == 2)
		current || result == -1
		(result == 1) == (current && (state == 0 || state == 3) && action == 1)
		(result == 2) == (current && state == 1 && action == 2)
		(result == 3) == (current && (state == 1 || state == 2) && action == 4)
		(result == 4) == (current && state == 2 && action == 3 && form)
		(result == 0) == (current && state == 2 && action == 3 && !form)
{
	if !current { return -1 }
	if action == 1 && (state == 0 || state == 3) { return 1 }
	if action == 2 && state == 1 { return 2 }
	if action == 3 && state == 2 { return if form { 4 } else { 0 } }
	if action == 4 && (state == 1 || state == 2) { return 3 }
	return -1
}

// The expected incarnation can be zero for a never-created destination.
// A remove and remake cannot accept a write from an earlier visit.
pub fn model_panel_epoch(expected int, actual int, make bool, present bool) bool
	ensures
		result == (expected >= 0 && expected == actual && make != present && (make || expected > 0))
		!result || expected == actual
{
	if expected < 0 || expected != actual || make == present { return false }
	return make || expected > 0
}
