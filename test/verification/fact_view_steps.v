module contracts

fn quiet_then_gap(known int, head int, access int, next int) int
	ensures
		known == next || result == next
		next < 0 || result <= next
{
	prior := fact_cursor(known, head, access)
	return fact_cursor(known, next, prior)
}

fn quiet_then_role(known int, head int, changed int) bool
	ensures
		!result
{
	return fact_quiet(known, head, changed, true) && fact_quiet(known, head, changed, false)
}

fn activity_revoked(initial int, final_rank int, from i64, until i64) bool
	ensures
		final_rank > 0 || !result
		until >= from || !result
{
	before := activity_access(true, true, true, initial)
	after := activity_access(true, true, true, final_rank)
	return before && activity_release(true, true, after, from, until, false)
}

fn activity_replaced(same bool, registered bool, rank int, now i64) bool
	ensures
		!result || (same && registered && rank > 0)
{
	return activity_release(same, registered, activity_access(true, true, true, rank), now, now, false)
}

fn selection_restored(access bool, installed bool, returned bool) int
	ensures
		!access || !installed || !returned || result == 2
		access || result == 0
{
	empty := fact_selection(access, installed, false)
	return fact_selection(empty != 0, installed, returned)
}

fn order_reversed(a bool, b bool, less bool, descending bool) int
	ensures
		result == 0
{
	x := fact_order(a, b, if less { -1 } else { 1 }, descending)
	y := fact_order(b, a, if less { 1 } else { -1 }, descending)
	return x + y
}

fn publisher_replay(version int, active int, authorized bool, prior bool) int
	ensures
		result != 2
		authorized || result == 0
		version == active || result == 0
{
	first := fact_republish(authorized, true, true, version, active, true, prior)
	return fact_republish(authorized, true, true, version, active, true, first != 0)
}

fn seed_duplicate(same bool, alive bool) int
	ensures
		result != 2
		same || result == 0
{
	first := seed_action(alive, true, false, false, false)
	return seed_action(alive, true, false, first == 2, same)
}
