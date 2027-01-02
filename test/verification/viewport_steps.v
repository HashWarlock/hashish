module contracts

fn viewport_yield_then_resize(user bool, growth bool) bool
	ensures
		result == user
{
	apply := viewport_step(true, user, false, false, growth)
	return viewport_step(apply != 0, false, false, false, true) == 0
}

fn viewport_expiry_then_retry(growth bool, final_position bool, y bool, x bool) bool
	ensures
		result == (growth && !(final_position && y && x))
{
	retry := viewport_step(true, false, false, true, growth)
	return viewport_step(retry == 3, false, viewport_arrived(final_position, y, x), false, true) == 2
}

fn viewport_no_restore_during_motion(follow bool, moving bool, growth bool) bool
	ensures
		result == (!follow && !moving)
{
	mode := viewport_redraw(true, follow, moving)
	return viewport_step(mode == 2, false, false, false, growth) > 0
}

fn viewport_reject_missing_coordinate(fields int, path bool, end_flag bool, anchors bool) bool
	ensures
		!result
{
	return viewport_pane(fields, path, viewport_value(true, false, true), end_flag, anchors)
}
