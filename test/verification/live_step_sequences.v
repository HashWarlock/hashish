module contracts

pub fn live_committed_step(phase int, at i64, call bool, text bool) bool
	ensures
		result
{
	visible := live_visible(phase, at, true)
	return live_position(visible, !call, call, text) == 0 && !live_call(visible, at, at, true)
}

pub fn live_order_step(visible bool) bool
	ensures
		result
{
	first := live_position(visible, false, true, false)
	last := live_position(visible, false, true, true)
	thought := live_position(visible, true, false, true)
	return (visible && first == 1 && last == 2 && thought == 1)
		|| (!visible && first == 0 && last == 0 && thought == 0)
}

pub fn live_reused_call_step(at i64, selected i64) bool
	ensures
		result
{
	return at == selected || !live_call(live_visible(1, at, false), at, selected, true)
}

pub fn live_summary_step(named bool, enabled bool, started bool) bool
	ensures
		result
{
	return !live_signal(live_offer(true, true, named, enabled), true, true, started, 0, 0)
}

pub fn live_duplicate_step(exact bool, bound bool) bool
	ensures
		result
{
	accepted := live_signal(live_offer(true, false, true, true), exact, bound, false, 0, 0)
	return !accepted || !live_signal(true, exact, bound, accepted, 0, 0)
}

pub fn live_retire_step(text bool, tool bool) bool
	ensures
		result
{
	start := live_keep(true, false, false, false)
	visible := live_keep(false, start, text, tool)
	return visible == (text || tool) && !live_keep(false, visible, false, false)
}

pub fn live_lease_step(owner bool, allowed bool, until i64, now i64) bool
	ensures
		result
{
	visible := live_view(owner, allowed, true, true, false, until, now)
	return !visible || (!live_view(owner, false, true, true, false, until, now)
		&& !live_view(owner, allowed, true, true, false, until, until)
		&& !live_view(false, allowed, true, true, false, until, now))
}
