module contracts

fn private_after_demotion(before int, after int, closed bool) bool
	ensures
		!result || (before >= 3 && after >= 3)
		!closed || !result || (before == 4 && after == 4)
{
	return creation_refusal(0, 1, true, before, 3, true, true, false, true, false, false) == 0
		&& creation_private(true, closed, before)
		&& creation_refusal(0, 1, true, after, 3, true, true, false, true, false, false) == 0
		&& creation_private(true, closed, after)
}

fn creation_locked_after_offer(rank int, now_locked bool, invalid bool, listed bool, blocked bool) bool
	ensures
		!result || (!now_locked && !invalid && !listed && !blocked)
		!result || (rank >= 3 && rank <= 4)
{
	offered := creation_refusal(0, 1, false, rank, 3, false, false, false, true, false, false)
	p := creation_policy(invalid, blocked, listed, now_locked)
	return offered == 0 && creation_refusal(p, 1, false, rank, 3, false, false, false, true, false, false) == 0
}

fn creation_worker_ticks(rank int, people bool, tick bool, active bool) bool
	ensures
		!result || (!people && tick && active && rank == 4)
{
	audience := if people { 2 } else { 1 }
	return creation_refusal(0, audience, true, rank, 4, tick, false, true, active, false, false) == 0
}

fn creation_known_leaf(rank int, worker bool, child bool) bool
	ensures
		!result
{
	return creation_refusal(0, 1, worker, rank, 1, true, child, !child, false, false, false) == 0
}

fn creation_lost_override(rank int, worker bool, child bool) bool
	ensures
		!result
{
	return creation_refusal(0, 1, worker, rank, 3, true, false, false, child, true, false) == 0
		&& creation_refusal(0, 1, worker, rank, 3, true, false, false, child, true, true) == 0
}

fn creation_opaque_policy(rank int, worker bool, full bool, here bool) bool
	ensures
		!result
{
	p := creation_policy(false, true, full, true)
	return creation_refusal(p, 2, worker, rank, 4, true, false, false, here, true, here) != 2
}

fn creation_policy_reader(same bool, layer bool) int
	ensures
		result != 0
		same || result == 2
{
	return creation_change(same, false, layer)
}

fn creation_hidden_after_watch(rank int, current int, live bool, shown bool, cancelled bool) bool
	ensures
		!result || (shown && current >= 1 && current <= 4 && live && !cancelled)
{
	return creation_read(true, rank, true, true, false) && creation_read(shown, current, live, true, cancelled)
}

fn creation_removed_before_open(rank int, signed bool, visible bool) bool
	ensures
		!result
{
	return creation_read(visible, rank, false, signed, false)
}
