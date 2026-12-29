module contracts

fn runner_revoked_after_link(holds int, generation u64, requested u64, closing bool) bool
	ensures
		!result
{
	bound := runner_binding(holds, false, false, true, false)
	return runner_bound(bound, generation, requested, false, closing)
}

fn runner_rebind_after_loss(holds int, old u64, current u64, allowed bool) bool
	ensures
		!result
{
	detached := runner_binding(holds, false, false, true, true)
	restored := runner_binding(holds, false, false, true, false)
	if old == current { return false }
	return runner_bound(detached, old, old, allowed, false)
		|| runner_bound(restored, current, old, allowed, false)
}

fn runner_rollout_after_stop(holds int, suspended bool, closing bool, allowed bool) bool
	ensures
		result == (holds >= 1 && holds <= 256 && !suspended && !closing && allowed)
{
	// A rollout can clear a failure. The original suspension survives.
	after := runner_binding(holds, suspended, false, false, false)
	return after == 1 && worker_launch(allowed, suspended, true, holds, closing)
}

fn runner_last_hold_left(holds int, generation u64, allowed bool) bool
	ensures
		result == (holds > 1 && holds <= 256 && generation != 0 && allowed)
{
	left := worker_holds(holds, -1)
	bound := runner_binding(left, false, false, true, false)
	return runner_bound(bound, generation, generation, allowed, false)
}

fn runner_after_apply(current bool, compared bool, rejected int, policy int, changed bool,
	failed bool, holds int, suspended bool, closing bool, allowed bool) bool
	ensures
		result == (current && compared && rejected == 0 && policy == 0 && !changed && failed &&
			holds >= 1 && holds <= 256 && !suspended && !closing && allowed)
		!result || (!closing && allowed && !suspended)
{
	if !failed || !runner_apply(current, compared, rejected, policy, changed) { return false }
	return worker_launch(allowed, suspended, true, holds, closing)
}
