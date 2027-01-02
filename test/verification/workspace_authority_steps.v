module contracts

fn held_share_loss(first int, last int, worker bool, signed bool, at i64) bool
	ensures
		!result || (first == 4 && last == 4 && signed)
{
	before := workspace_right(first, worker, 6)
	turn := workspace_right(last, worker, 6)
	return before && workspace_turn(signed, turn, at, at)
}

fn worker_editor_hides(candidate bool, guarded bool) int
	ensures
		result == 0
{
	return placement_action(workspace_right(3, true, 5), candidate, guarded, 3)
}

fn foreign_placement(rank int, worker bool, guarded bool) int
	ensures
		result == 0 || result == 1
{
	return placement_action(workspace_right(rank, worker, 3), false, guarded, rank)
}

fn guard_switch(quiet bool, active bool, shown bool) bool
	ensures
		result == (!active || shown)
{
	return placement_visible(true, quiet, true, active, shown)
}

fn guard_management(rank int, worker bool, here bool, visible bool) int
	ensures
		result != 2
		result == 0 || rank == 4
{
	move := workspace_right(rank, worker, 3)
	hide := workspace_right(rank, worker, 5)
	places := placement_action(true, true, true, rank) == 3
	return placement_row(here, visible, false, places, move, hide, false)
}

fn placement_ends(src int, dst int, worker bool, shares bool, below bool, visible bool) bool
	ensures
		!result || src == 4 && dst >= 3 && dst <= 4
		!result || shares && (!below || visible)
{
	from := workspace_right(src, worker, 3)
	to := workspace_right(dst, worker, 3)
	can_share := workspace_right(src, worker, 6)
	return placement_move(to, from, shares && can_share, below, visible)
}

fn grant_after_demotion(rank int, offered bool, protected bool, outside bool) int
	ensures
		result == 0 || rank == 4
		result != 4 || offered && !protected && !outside
{
	return workspace_assignment(workspace_right(rank, false, 6), offered, protected, outside)
}
