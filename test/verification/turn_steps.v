module contracts

// A lost receipt on either side of the hook-task commit. Recovering a
// saved decision must resume the task without asking the hook again.
pub fn turn_hook_step(committed bool, closing bool, authorized bool, head i64) int
	requires
		head >= 2
		head < 65535
	ensures
		(result == 0) == (closing || !authorized)
		(result == 3) == (!closing && authorized && !committed)
		(result == 4) == (!closing && authorized && committed)
{
	phase := turn_phase(true, true, true, committed)
	if !turn_publish(closing, authorized, true, phase, phase, head, head + 1) { return 0 }
	return phase
}

// The second call can return first. A prior winner can only be replaced
// by a later call in declaration order.
pub fn turn_pair_step(second_first bool, first bool, second bool) int
	ensures
		(result == 1) == second
		(result == 0) == (first && !second)
		(result == -1) == (!first && !second)
{
	if second_first {
		winner := turn_handoff(-1, 1, second)
		return turn_handoff(winner, 0, first)
	}
	winner := turn_handoff(-1, 0, first)
	return turn_handoff(winner, 1, second)
}

pub fn turn_batch_step(final bool, all bool) int
	ensures
		(result == 0) == !final
		(result == 1) == (final && !all)
		(result == 3) == (final && all)
{
	if !turn_select(false, final, false, all) { return 0 }
	if !turn_select(false, final, true, all) { return 1 }
	if !turn_select(false, final, true, all) { return 2 }
	return 3
}

pub fn turn_close_step(active bool, allowed bool) bool
	ensures
		result
{
	if turn_publish(true, allowed, true, 3, 3, 2, 2) { return false }
	early := turn_release(true, active, false)
	if active && early { return false }
	late := turn_release(true, false, early)
	return early != late && !turn_release(true, false, true)
}
