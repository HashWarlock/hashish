module contracts

fn board_agent_cannot_clear(grant bool) bool
	ensures
		!result
{
	return board_access(5, true, false, true, false, true, true, grant, true, true)
}

fn board_reader_cannot_write(op int) bool
	requires
		op >= 1 && op <= 5
	ensures
		!result
{
	return board_access(op, true, true, false, false, true, false, false, false, false)
}

fn board_revoke_during_edit(before i64, after i64) bool
	requires
		before != after
	ensures
		!result
{
	ok := board_access(2, true, true, false, false, true, true, false, false, false)
	return board_current(before, after, ok, true)
}

fn board_duplicate_delivery(current i64) i64
	requires
		current >= 0 && current < 9007199254740991
	ensures
		result == current + 1
{
	first := board_revision(current, current, board_apply(1, false, false, false) == 2)
	return board_revision(first, -1, board_apply(1, false, true, false) == 2)
}

fn board_reject_stale_resize(current i64) i64
	requires
		current >= 0 && current < 9007199254740991
	ensures
		result == -1
{
	first := board_revision(current, current, true)
	return board_revision(first, current, true)
}

fn board_after_clear(z i64) i64
	requires
		z >= 0 && z <= 9007199254740989
	ensures
		result == z + 2
{
	prior := board_next_z(z, 1)
	cleared := board_next_z(prior, 0)
	return board_next_z(cleared, 1)
}

fn board_free_space(chars i64) bool
	requires
		chars >= 0 && chars <= 500000
	ensures
		result
{
	return board_quota(5001, 200000, chars) == 1 && board_quota(5000, 200000, chars) == 0
}

fn board_overdraw(items i64) int
	requires
		items >= 1 && items <= 5000
	ensures
		result == 2
{
	return board_quota(items, 199999 + board_stroke(4), 0)
}

fn board_erase_bounded(count i64) i64
	requires
		count >= 0 && count <= 1000
	ensures
		result >= 500 && result <= 1000
{
	return count + 500 - board_discard(count + 500)
}

fn board_lost_restore(present bool) int
	ensures
		result == 0
{
	return board_apply(board_inverse(3, true), false, present, false)
}

fn board_no_overwrite() int
	ensures
		result == 0
{
	return board_apply(board_inverse(1, false), false, true, true)
}

fn board_oversized_history(size int) int
	requires
		size > 524288
	ensures
		result == 0
{
	return board_history(size, 0, size)
}

fn board_full_history(size int) int
	requires
		size > 0 && size <= 524288
	ensures
		result == 2
{
	return board_history(size, 100, size)
}
