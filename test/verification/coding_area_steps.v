module contracts

fn area_picked_group_bypasses_preview(placement int, transcript bool, right bool) bool
	requires
		placement >= 0 && placement <= 2
	ensures
		result
{
	choice := area_destination(placement, true, transcript, right, true, true, true)
	return choice != 0 && area_preview(false, true, true, choice) == 0
		&& (choice == 1) == (!transcript || placement == 2)
		&& (choice == 2) == (transcript && placement == 0 && right)
}

fn area_file_preview_replaces_only_matching_group(last bool, other bool) bool
	ensures
		result
{
	first := area_destination(2, false, false, false, false, last, other)
	second := area_destination(2, false, false, false, true, last, other)
	return first == 6 && area_preview(false, false, true, first) == 1
		&& second == 3 && area_preview(false, false, true, second) == 2
		&& area_preview(true, false, true, second) == 0
		&& area_preview(false, false, false, second) == 0
}

fn area_drop_then_open(transcript bool, moved bool, other bool) bool
	ensures
		result
{
	landing := area_landing(true, transcript, true, moved)
	next := area_destination(0, false, false, false, false, landing, other)
	return (next == 4) == (!transcript && moved)
		&& !area_landing(false, transcript, true, moved)
		&& !area_landing(true, transcript, false, moved)
}

fn area_focus_on_close(in_group bool, recent bool, neighbour bool) bool
	ensures
		result
{
	fallback := area_fallback(true, in_group, recent, neighbour)
	return (fallback == 1) == in_group && (fallback == 2) == (!in_group && recent)
		&& (fallback == 4) == (!in_group && !recent && !neighbour)
		&& area_fallback(false, in_group, recent, neighbour) == 0
		&& !area_activate(false, false, true) && area_activate(false, false, false)
}

fn area_revoke_before_write(expected int, current int, editor bool) bool
	ensures
		result
{
	complete := area_retained(false, true, true, false)
	return !complete && area_retained(true, false, false, false)
		&& !area_commit(true, editor, complete, true, expected, current)
		&& !area_commit(true, editor, true, false, expected, current)
		&& !area_commit(false, editor, true, true, expected, current)
		&& !area_commit(true, false, true, true, expected, current)
}

fn area_replay_cannot_overwrite_newer(expected int, current int) bool
	requires
		current >= 0 && current < 2147483647
	ensures
		result
{
	return area_commit(true, true, true, true, current, current)
		&& area_commit(true, true, true, true, expected, current) == (expected == current)
		&& !area_commit(true, true, true, true, current, current + 1)
}

fn area_size_limits(count int, nodes int, depth int, bytes int) bool
	ensures
		result
{
	return !area_shape(false, count, nodes, depth, bytes)
		&& area_shape(true, 48, 95, 24, 65536)
		&& !area_shape(true, 49, nodes, depth, bytes)
		&& !area_shape(true, count, nodes, depth, 65537)
}

fn area_phone_back_returns_to_chat(recent bool) bool
	ensures
		result
{
	first := area_navigation(true, false, false, true, false)
	next := area_navigation(true, false, false, true, true)
	back := area_close_move(true, true, recent)
	return first == 1 && next == 2 && (back == 2) == recent && (back == 3) == !recent
		&& area_navigation(true, false, true, true, recent) == 2
		&& area_close_move(false, true, recent) == 0
}

fn area_preview_history_is_bounded(narrow bool, between bool) bool
	ensures
		result
{
	placement := area_destination(2, false, false, false, true, false, false)
	replace := area_preview(false, false, true, placement)
	return replace == 2 && area_navigation(true, false, replace == 2, narrow, between) == 2
		&& area_navigation(false, false, true, narrow, between) == 0
		&& area_navigation(true, true, false, narrow, between) == 0
}

fn area_piece_history(narrow bool, between bool, pending bool) bool
	ensures
		result
{
	separate := area_piece_move(true, true, false, pending, true, narrow, between)
	background := area_piece_move(true, false, false, false, false, narrow, between)
	return (separate == 2) == !narrow && (separate == 3) == narrow && background == 1
		&& area_piece_move(false, true, true, true, true, narrow, between) == 0
}
