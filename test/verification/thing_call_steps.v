module contracts

fn thing_brief_write(running int, starts i64) int
	requires
		running >= 0 && running < 2147483647
		starts >= 0 && starts < 9223372036854775807
	ensures
		result == 2 || result == 3
		(result == 3) == (running == 0)
{
	if !thing_call_enter(running, true, starts) { return 0 }
	left := thing_call_leave(running + 1)
	return thing_call_quiet(true, running, left, starts, starts + 1)
}

fn thing_complete_last_write(running int, starts i64, cancelled bool) bool
	requires
		running > 0
		starts >= 0
	ensures
		result == (!cancelled && running == 1)
{
	left := thing_call_leave(running)
	action := thing_call_quiet(true, running, left, starts, starts)
	return action == 3 && thing_call_ready(true, cancelled, true, left)
}

fn thing_released_watch(before int, running int, starts i64, now i64) bool
	ensures
		!result
{
	return thing_call_quiet(false, before, running, starts, now) == 1
}

fn thing_idle_restart(stopped bool, cancelled bool, running int, starts i64) bool
	requires
		running >= 0
		starts >= 0
	ensures
		result == (!stopped && !cancelled && running == 0)
{
	if !thing_call_ready(!stopped, cancelled, true, running) { return false }
	return thing_call_quiet(true, running, running, starts, starts) == 1
}
