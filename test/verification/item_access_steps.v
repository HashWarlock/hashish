module contracts

fn item_child_cannot_share(home int, denied bool, child int, here bool) bool
	ensures
		!result || (home == 4 && child == 4 && here)
{
	rank := item_rank(home, denied, true, child)
	return item_share(here, false, child == 4, true, rank)
}

fn item_blocked_below(through int) bool
	ensures
		!result
{
	return item_rank(0, true, true, through) != 0
}

// No invalid or consumed bearer can erase the record needed for
// revocation, even after archival, expiry or removal of its target.
fn item_spent_archive(proof bool, current bool, available bool) int
	ensures
		result == 0
{
	spent := link_spend(true, true, true)
	return item_visit(link_gate(proof, 1, 1, !spent, current), false, available)
}

fn item_archive_visit(current bool, target bool) int
	ensures
		result == 3
{
	gate := link_gate(true, 0, 1, false, current)
	return item_visit(gate, false, target)
}

fn item_archive_boundaries(target i64, sibling i64, nearest bool) bool
	ensures
		!result || (nearest && target > 0 && sibling == target)
{
	change := item_archive(true, true, true, nearest, true, false)
	return change == 3 && item_restore(false, true, sibling, target)
}

fn item_restored_link(current bool, available bool, admin bool, rank int) bool
	ensures
		!result || (current && available && admin && rank == 4)
{
	seen := item_visit(link_gate(true, 0, 1, false, current), true, available)
	return seen == 2 && item_share(available, false, admin, true, rank)
}
