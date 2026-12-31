module contracts

// Pi layout pane-splits, pane-chips and tab-menu (MIT, docs/vroom/PI-LICENSE).
// A visible body can handle commands. Kept bodies remain inert.
// 0 unmount, 1 retain hidden, 2 show.
pub fn host_body(listed bool, phone bool, selected bool, active bool, zoom_out bool, keep bool) int
	ensures
		result >= 0 && result <= 2
		listed || result == 0
		!listed || phone || !active || !zoom_out || result == 1
		(result == 2) == (listed && ((phone && selected) || (!phone && active && !zoom_out)))
		result != 1 || (listed && (keep || (!phone && active)))
		!listed || !keep || result != 0
{
	if !listed { return 0 }
	if phone && selected { return 2 }
	if !phone && active && !zoom_out { return 2 }
	if keep || (!phone && active) { return 1 }
	return 0
}

// An event can only reach the layout and revision where it began.
pub fn host_event(alive bool, same bool, issued i64, received i64, allowed bool) bool
	ensures
		result == (alive && same && issued > 0 && issued == received && allowed)
		!result || issued == received
		!result || alive && allowed
{
	return alive && same && issued > 0 && issued == received && allowed
}

// 0 no handler, 1 the pane's scope, 2 a hosted view. A header
// starts outside a nested view. A body can find its pane's commands.
pub fn host_command(visible bool, header bool, hosted bool, in_header bool, admitted bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!visible || !admitted || (header && !in_header && hosted))
		result != 2 || (hosted && !header && !in_header && admitted)
		result != 1 || (!hosted || in_header)
{
	if !visible || !admitted || (header && !in_header && hosted) { return 0 }
	if !in_header && hosted { return 2 }
	return 1
}

// 1 close, 2 others, 3 right, 4 all. Disabled actions never select
// an unclosable pane, even when the target is the last tab.
pub fn host_close(kind int, at int, index int, total int, closable bool) bool
	ensures
		!result || (closable && total > 0 && total <= 48 && at >= 0 && at < total && index >= 0 && index < total)
		!result || (kind >= 1 && kind <= 4)
		!result || kind == 1 || total > 1
		!result || kind != 1 || at == index
		!result || kind != 2 || at != index
		!result || kind != 3 || index > at
{
	if !closable || total < 1 || total > 48 || at < 0 || at >= total || index < 0 || index >= total { return false }
	if kind == 1 { return at == index }
	if total < 2 { return false }
	if kind == 2 { return at != index }
	if kind == 3 { return index > at }
	return kind == 4
}

// 0 ignore, 1 reorder/join, 2 split. A centre drop within its own
// group leaves the arrangement and history untouched.
pub fn host_drop(own bool, desktop bool, listed bool, same bool, band bool, edge int) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (own && desktop && listed)
		result != 2 || (edge > 0 && edge <= 4 && !band)
		result != 1 || (band || (!same && edge == 0))
		!same || band || edge != 0 || result == 0
{
	if !own || !desktop || !listed { return 0 }
	if band { return 1 }
	if edge < 0 || edge > 4 { return 0 }
	if edge > 0 { return 2 }
	if same { return 0 }
	return 1
}

// Signed displacement in CSS pixels. The 3:2 test is strict.
// -1 previous, 1 next. Bound the deltas before scaling.
pub fn host_swipe(own bool, phone bool, touch bool, dx int, dy int) int
	ensures
		result >= -1 && result <= 1
		result == 0 || (own && phone && touch)
		result != 1 || dx <= -60
		result != -1 || dx >= 60
		dx <= -60 || dx >= 60 || result == 0
		dx < -1000000 || dx > 1000000 || dy < -1000000 || dy > 1000000 ||
			((result == 1) == (own && phone && touch && dx <= -60 && 2 * dx < 3 * dy && 2 * dx < -3 * dy))
		dx < -1000000 || dx > 1000000 || dy < -1000000 || dy > 1000000 ||
			((result == -1) == (own && phone && touch && dx >= 60 && 2 * dx > 3 * dy && 2 * dx > -3 * dy))
{
	if !own || !phone || !touch || dx < -1000000 || dx > 1000000 || dy < -1000000 || dy > 1000000 { return 0 }
	if dx <= -60 && 2 * dx < 3 * dy && 2 * dx < -3 * dy { return 1 }
	if dx >= 60 && 2 * dx > 3 * dy && 2 * dx > -3 * dy { return -1 }
	return 0
}
