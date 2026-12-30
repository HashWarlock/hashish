module contracts

fn worker_hidden_board(slot int, generation i64) bool
	ensures
		!result
{
	return board_worker_gate(slot, true, false, true, true, true, generation, generation, false)
}

fn worker_person_denied(slot int, epoch i64) bool
	ensures
		!result
{
	return board_worker_gate(slot, false, true, true, true, true, epoch, epoch, false)
}

fn worker_viewer_only(slot int) bool
	ensures
		result == (slot == 2 || slot == 3)
{
	return board_worker_gate(slot, true, true, true, false, false, 1, 1, false)
}

fn worker_make_refused() bool
	ensures
		!result
{
	return board_worker_gate(1, true, true, true, true, false, 1, 1, false)
}

fn worker_after_rotation(before i64, after i64) bool
	ensures
		!result || (before == after && before > 0)
{
	return board_worker_gate(4, true, true, true, true, false, before, after, false)
}

fn worker_mutation_not_replayed(slot int) bool
	ensures
		!result
{
	return slot >= 4 && board_worker_safe(slot)
}

fn worker_view_full_region() int
	ensures
		result == 5000
{
	return board_worker_fetch(2)
}

fn worker_budget_exact() i64
	ensures
		result == 51200
{
	partial := board_worker_charge(0, 51189, 51200, true, false)
	return board_worker_charge(partial, 9, 51200, false, false)
}

fn worker_budget_one_past() i64
	ensures
		result == -1
{
	partial := board_worker_charge(0, 51189, 51200, true, false)
	return board_worker_charge(partial, 10, 51200, false, false)
}

fn worker_mention_budget(cost i64) i64
	ensures
		result <= 128
		cost < 83 || result == -1
{
	return board_worker_charge(45, cost, 128, true, true)
}

fn worker_more_than_fetch() int
	ensures
		result == 4800
{
	return board_worker_left(board_worker_fetch(3), 200, 4400)
}

fn worker_cursor_stalled(z i64) i64
	ensures
		result == -2
{
	return board_worker_next(board_worker_left(4, 2, 0), 2, z, z)
}

fn worker_last_page() i64
	ensures
		result == -1
{
	return board_worker_next(board_worker_left(3, 3, 0), 3, 4, 7)
}

fn worker_unwatched_delay(count int) int
	ensures
		result == 0
{
	return board_walk_delay(board_walk_count(count, true, false))
}

fn worker_walk_budget(count int) int
	ensures
		result >= 0 && result <= 2000
{
	n := board_walk_count(count, true, true)
	return board_walk_delay(n) * n
}

fn worker_walk_stop(stopped bool) int
	ensures
		result != 2 || !stopped
		!stopped || result == 0
{
	return board_walk_action(true, stopped, false, 0, false, false)
}

fn worker_walk_revoked(epoch i64) int
	ensures
		epoch == 1 || result == 0
{
	live := board_worker_gate(4, true, true, true, true, false, 1, epoch, false)
	return board_walk_action(live, false, false, 0, false, false)
}

fn worker_cancel_after_error(stopped bool) int
	ensures
		result == 4
{
	return board_walk_action(true, stopped, false, 0, true, false)
}

fn worker_sketch_failure_does_not_block_draw() int
	ensures
		result == 2
{
	return board_walk_action(true, false, false, 12, false, false)
}
