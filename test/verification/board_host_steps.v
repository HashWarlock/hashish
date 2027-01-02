module contracts

fn board_host_outsider(rank int, person bool) int
	ensures
		result == 0
{
	return board_role(rank, person, !person, false)
}

fn board_host_admin_agent() int
	ensures
		result == 7
{
	return board_role(4, false, true, true)
}

fn board_host_member_demotion(person bool) bool
	ensures
		!result
{
	return board_role(1, person, !person, true) >= 3
}

fn board_host_hold_revoked(epoch i64, current i64) bool
	requires
		epoch != current
	ensures
		!result
{
	return board_view_live(true, true, true, epoch, current)
}

fn board_host_cursor_other_user() int
	ensures
		result == 0
{
	return board_resume(false, true, true, false)
}

fn board_host_first_then_move(now i64) i64
	requires
		now >= 0 && now <= 9007199254740891
	ensures
		result == now + 100
{
	first := board_publish(now, 0, true, false)
	return board_publish(now, first, false, false)
}

fn board_host_move_then_leave(now i64) i64
	requires
		now >= 0 && now <= 9007199254740891
	ensures
		result == 0
{
	move := board_publish(now, 0, false, false)
	return board_publish(now, move, false, true)
}

fn board_host_missed_commit(current i64) bool
	requires
		current >= 0 && current <= 9007199254740989
	ensures
		!result
{
	return board_follow(current, current + 1, current + 2, true, false)
}

fn board_host_dropped_row(before i64, seq i64) bool
	ensures
		!result
{
	return board_text_current(true, true, false, before, before, seq, seq)
}

fn board_host_duplicate_edit(seq i64) bool
	requires
		seq >= 1 && seq <= 9007199254740989
	ensures
		!result
{
	return board_text_current(true, true, true, 1, 1, seq, seq + 1)
}

fn board_host_insert_before_local(n int) int
	requires
		n >= 1 && n < 2000
	ensures
		result == n + 1
{
	return board_splice(n, n, 0, 0, 0, 1)
}

fn board_host_replace_conflict(n int) int
	requires
		n >= 1 && n <= 2000
	ensures
		result == -1
{
	return board_splice(n, 0, 1, 0, 1, 1)
}

fn board_host_selection_moved(session bool) int
	ensures
		result == 2
{
	return board_send_gate(true, false, session, true, true, 1, 1)
}

fn board_host_send_withdrawn(before i64, after i64) int
	requires
		before != after
	ensures
		result == 4
{
	return board_send_gate(true, true, true, true, true, before, after)
}
