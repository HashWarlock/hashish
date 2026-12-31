module contracts

// Pi hosted-route and PageView (MIT, docs/vroom/PI-LICENSE).
// A still visible page can draw. Only the decided page can replace an address.
pub fn page_paint_current(decided bool, held bool, matches bool) bool
	ensures
		result == (decided && !held && matches)
{
	return decided && !held && matches
}

// A new target gets a fresh Settings face. Apps own a single mount while
// focus changes. Permission and component revisions always reset a mount.
pub fn page_paint_keep(mounted bool, app bool, same_target bool, same_component bool, same_access bool) bool
	ensures
		result == (mounted && same_component && same_access && (app || same_target))
		!result || same_component
		!result || same_access
		app || same_target || !result
{
	if !mounted || !same_component || !same_access { return false }
	return app || same_target
}

pub fn page_paint_redraw(keep bool, same_props bool) bool
	ensures
		result == (!keep || !same_props)
{
	return !keep || !same_props
}

// 0 invalid, 1 requested value, 2 start value and a correction.
pub fn page_parse_result(valid bool, start bool, roundtrip bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == valid
		(result == 2) == (!valid && start && roundtrip)
		(result == 0) == (!valid && (!start || !roundtrip))
{
	if valid { return 1 }
	if !start || !roundtrip { return 0 }
	return 2
}

pub fn page_paint_fix(malformed bool, current bool, already bool, different bool) bool
	ensures
		result == (malformed && current && !already && different)
		!result || current
		!result || !already
{
	return malformed && current && !already && different
}

// Classify a late result by both the history slot and the page. An
// overlay may have changed while the underlying page stayed the same.
pub fn page_paint_publish(start i64, finish i64, same_page bool, same_current bool, same_props bool, grant bool) bool
	ensures
		result == (start > 0 && start == finish && same_page && same_current && same_props && grant)
		!result || start == finish
		!result || grant
{
	return start > 0 && start == finish && same_page && same_current && same_props && grant
}

pub fn page_layer_active(open bool, pending bool, owns_slot bool, active bool) bool
	ensures
		result == (open && !pending && owns_slot && active)
		!result || owns_slot
		!result || !pending
{
	return open && !pending && owns_slot && active
}
