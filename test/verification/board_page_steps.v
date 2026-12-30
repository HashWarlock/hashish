module contracts

fn page_reader_can_only_view(op int) bool
	ensures
		result == (op == 1 || op == 2 || op == 9)
{
	return board_page_gate(op, true, true, false, false, 1, 1)
}

fn page_missing_grant(op int, draw bool, wipe bool) bool
	ensures
		!result
{
	return board_page_gate(op, true, false, draw, wipe, 1, 1)
}

fn page_detached_frame(op int) bool
	ensures
		!result
{
	return board_page_gate(op, false, true, true, true, 4, 4)
}

fn page_rotated_grant(op int, new_epoch i64) bool
	ensures
		!result || new_epoch == 6
{
	return board_page_gate(op, true, true, true, true, 6, new_epoch)
}

fn page_drawer_cannot_clear(n i64) bool
	ensures
		!result
{
	return board_page_clear(board_page_gate(8, true, true, true, false, 1, 1), true, true, n, n)
}

fn page_confirm_only_same_revision(n i64, m i64) bool
	ensures
		result == (n >= 0 && n == m)
{
	return board_page_clear(board_page_gate(8, true, true, true, true, 1, 1), true, true, n, m)
}

fn page_consumed_confirmation(n i64) bool
	ensures
		!result
{
	return board_page_clear(true, false, true, n, n)
}

fn page_wrong_challenge(n i64) bool
	ensures
		!result
{
	return board_page_clear(true, true, false, n, n)
}

fn page_second_release_fails(n i64) i64
	ensures
		result == -1
{
	next := board_page_ticket(n, n, true)
	return board_page_ticket(next, n, true)
}

fn page_wrong_view(n i64) i64
	ensures
		result == -1
{
	return board_page_ticket(n, n, false)
}

fn page_reader_drags(tool int) int
	ensures
		result == 0 || result == 1
{
	return board_page_press(tool, false, false, 1, false)
}

fn page_lost_pointer(tool int, fingers int) int
	ensures
		result == 0
{
	return board_page_press(tool, true, false, fingers, true)
}

fn page_two_fingers_never_draw(tool int) int
	ensures
		result == 0 || result == 5
{
	return board_page_press(tool, true, false, 2, false)
}

fn page_text_access_lost(hit bool) int
	ensures
		result == 0
{
	return board_page_text(false, hit, true)
}

fn page_existing_label_is_shared() int
	ensures
		result == 2
{
	return board_page_text(true, true, true)
}

fn page_two_strokes_meet() int
	ensures
		result == 2
{
	return board_page_segment(2001 - board_page_segment(2001) + 1)
}

fn page_max_stroke(left int) int
	ensures
		result <= 2000 && result >= 0
{
	return board_page_segment(left)
}

fn page_added_stroke_cannot_refit(n int) bool
	ensures
		!result
{
	return board_page_fit(false, true, 1280, 720, n)
}

fn page_reload_keeps_camera(n int) bool
	ensures
		!result
{
	return board_page_fit(true, false, 390, 844, n)
}

fn page_move_stops_follow(visible bool) bool
	ensures
		!result
{
	return board_page_follow(true, visible, true, false)
}

fn page_departed_viewer() bool
	ensures
		!result
{
	return board_page_follow(true, false, false, false)
}

fn page_replaced_text(draw bool) bool
	ensures
		!result
{
	return board_page_editor(draw, true, false, true)
}
