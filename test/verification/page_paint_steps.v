module contracts

fn paint_again_when_current() bool
	ensures
		result
{
	before := page_paint_current(false, false, true)
	after := page_paint_current(true, false, true)
	return !page_paint_fix(true, before, false, true) && page_paint_fix(true, after, false, true)
		&& !page_paint_fix(true, after, true, true)
}

fn paint_retain_without_redraw() bool
	ensures
		result
{
	keep := page_paint_keep(true, true, true, true, true)
	return keep && !page_paint_redraw(keep, true) && page_paint_redraw(keep, false)
}

fn paint_switch_settings() bool
	ensures
		result
{
	return !page_paint_keep(true, false, false, true, true)
}

fn paint_late_answer(slot i64, newer i64) bool
	requires
		slot != newer
	ensures
		result
{
	return !page_paint_publish(slot, newer, true, true, true, true)
}

fn paint_no_access(slot i64) bool
	ensures
		result
{
	return !page_paint_keep(true, true, true, true, false)
		&& !page_paint_publish(slot, slot, true, true, true, false)
}

fn paint_reject_bad_start() bool
	ensures
		result
{
	return page_parse_result(false, true, false) == 0 && page_parse_result(false, false, true) == 0
		&& page_parse_result(false, true, true) == 2
}

fn paint_never_rewrite_held(decided bool, matches bool) bool
	ensures
		result
{
	return !page_paint_fix(true, page_paint_current(decided, true, matches), false, true)
}

fn paint_sheet_back() bool
	ensures
		result
{
	return page_layer_active(true, false, true, true) && !page_layer_active(true, true, true, true)
		&& !page_layer_active(true, false, false, true) && !page_layer_active(true, false, true, false)
}
