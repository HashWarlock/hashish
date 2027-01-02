module contracts

fn browser_controls_reserve_step(n int) bool
	ensures
		result
{
	if !browser_reserve(n, 22) { return true }
	// Box, approach, press, ten moves, eight observations, release.
	return browser_observe(false, 7, n + 20) && browser_dispatch(true, false, true, false, n + 21)
}

fn browser_controls_interruption_step(closed bool, changed bool, same bool, ok bool) bool
	ensures
		result == (closed || (changed && (!same || !ok)))
{
	accepted := browser_return(true, closed, same, ok, 0, 0)
	return browser_retire(closed, changed, accepted)
}

fn browser_controls_after_end_step(closed bool, n int) bool
	ensures
		!result
{
	return browser_dispatch(true, closed, true, true, n) || browser_dispatch(false, closed, true, false, n)
}

fn browser_controls_disposal_step(pressed bool) bool
	ensures
		result == pressed
{
	closed := browser_retire(false, pressed, false)
	return !browser_cleanup(closed, true, false, false)
		&& browser_cleanup(closed, false, false, false)
		&& !browser_cleanup(closed, false, true, false)
}

fn browser_controls_swipe_step(phone bool, n int) bool
	ensures
		result == (phone && n >= 0 && n <= 4084)
{
	if !browser_motion(true, phone, true, false, browser_reserve(n, 12)) { return false }
	return browser_phase(true, -1) == 0 && browser_phase(true, 0) == 2
		&& browser_phase(true, 10) == 3 && browser_phase(true, 11) == 4
		&& browser_dispatch(true, false, true, false, n + 11)
}

fn browser_controls_quiet_step(animations int, visible bool) bool
	ensures
		result == (animations == 0 && visible)
{
	return browser_settled(true, animations, true, visible)
		&& !browser_settled(true, animations, false, visible)
		&& !browser_settled(true, animations, true, false)
}

fn browser_controls_probe_step(animations int, hit bool, ms i64) int
	ensures
		(result == 1) == (animations == 0 && hit && ms >= 0 && ms < 8000)
		result == 0 || result == 1
{
	return browser_probe(browser_settled(true, animations, true, hit), ms, 499)
}

fn browser_controls_key_step(n int, alt bool, ctrl bool, meta bool, shift bool) bool
	ensures
		result == (n >= 0 && n <= 4094)
{
	if !browser_reserve(n, 2) { return false }
	bits := browser_modifiers(alt, ctrl, meta, shift)
	return browser_key_allowed(40, bits, false) && browser_key_allowed(8, bits, true)
		&& !browser_key_allowed(40, bits, true) && !browser_key_allowed(8, bits, false)
		&& browser_dispatch(true, false, true, false, n + 1)
}

fn browser_controls_tap_step(phone bool, n int, on_top bool) bool
	ensures
		result == (phone && on_top && n >= 0 && n <= 4094)
{
	visible := browser_settled(true, 0, true, on_top)
	if !browser_motion(true, phone, visible, false, browser_reserve(n, 2)) { return false }
	return browser_dispatch(true, false, true, false, n + 1) && browser_phase(true, 0) == 2 && browser_phase(true, 11) == 4
}

fn browser_controls_missing_step(bytes int, focus bool) bool
	ensures
		!result
{
	return browser_element(false, false, focus, false, bytes) && (focus || bytes > 0)
}

fn browser_controls_projection_step(count int, fields int, bytes int) bool
	ensures
		!result
{
	return browser_accessible(count, fields, bytes) && (fields != count * 4 || count > 256 || bytes > 16384)
}

fn browser_controls_wheel_step(width int, height int) bool
	ensures
		result
{
	if !browser_start(true, width, height, true) { return true }
	return browser_wheel(width, height, 4, 4, 0, 100)
		&& browser_wheel(width, height, width - 4, 4, 0, 100)
		&& browser_wheel(width, height, 4, height - 4, 0, 100)
		&& browser_wheel(width, height, width - 4, height - 4, 0, 100)
}

fn browser_controls_outside_step() bool
	ensures
		result
{
	return !browser_wheel(390, 844, 390, 0, 1, 1) && !browser_wheel(390, 844, 0, 844, 1, 1)
		&& !browser_wheel(390, 844, 0, 0, 0, 0) && !browser_wheel(390, 844, 0, 0, 4097, 0)
}

fn browser_controls_navigation_step() bool
	ensures
		result
{
	return !browser_step(0, 2, false) && browser_step(0, 2, true)
		&& browser_step(1, 2, false) && !browser_step(1, 2, true)
}
