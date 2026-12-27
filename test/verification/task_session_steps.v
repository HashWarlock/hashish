module contracts

// Delivery and continuation are separate commits. Losing the first
// acknowledgement permits another delivery attempt, never another memo.
pub fn task_delivery_step(accepted bool, stored bool, restarted bool, consumed bool,
	closed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (accepted && stored && restarted && !consumed && !closed)
		(result == 0) == (closed || !accepted || !stored)
{
	route := task_route(true, closed, accepted, false, true)
	if route != 4 || !stored { return 0 }
	if task_route(true, false, true, true, true) != 3 { return 0 }
	wake := signal_wake(!consumed, false, true)
	if !task_continue(false, wake, restarted, consumed) { return 1 }
	if task_continue(true, wake, true, true) { return 0 }
	return 2
}

// A reverse-order pair wakes its parent twice in any mode, once in
// allSettled mode. The second wake is never visible on a failed commit.
pub fn task_pair_step(any bool, first bool, second bool, head i64) int
	requires
		head >= 1
		head <= 65534
	ensures
		(result == 0) == (!first || (!any && !second))
		(result == 1) == (any && first && !second)
		(result == 2) == (first && second)
{
	if !task_notify(head, head + 1, true, first) { return 0 }
	decision := task_join(any, 2, 1)
	if !task_notify(head + 1, head + 2, true, second) { return decision }
	if decision == 1 {
		if !task_checkpoint(any, 2, 1, 1) { return 0 }
		return task_join(any, 1, 1)
	}
	if !task_checkpoint(any, 2, 1, 0) { return 0 }
	return task_join(any, 2, 2)
}

// Once the host declines a foreground timer, neither its stale callback
// nor a second native tick may run the continuation. Cancellation wins
// when it takes the pending timer before the first tick.
pub fn task_timer_step(background bool, failed bool, cancel bool) int
	ensures
		(result == 1) == (!background && !cancel)
		result >= 0 && result <= 1
{
	if timer_fallback(background, false, failed) != 1 { return 0 }
	if timer_claim(false, true, false, false) != 0 { return -1 }
	stopped := timer_claim(false, true, false, cancel) == 2
	tick := timer_claim(stopped, true, true, false)
	if timer_claim(stopped || tick == 1, true, true, false) != 0 { return -1 }
	return tick
}
