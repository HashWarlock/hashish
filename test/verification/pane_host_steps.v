module contracts

fn host_revoked(phone bool, chosen bool, active bool, zoom_out bool, keep bool) bool
	ensures
		result
{
	return host_body(false, phone, chosen, active, zoom_out, keep) == 0
		&& host_command(false, phone, chosen, active, true) == 0
}

fn host_hidden(keep bool, chosen bool) bool
	ensures
		result
{
	return host_body(true, false, chosen, true, true, keep) == 1
		&& host_body(true, true, false, true, false, keep) != 2
}

fn host_header(allowed bool, live bool) bool
	ensures
		result
{
	return host_command(live, true, true, false, allowed) == 0
		&& host_command(live, true, true, true, allowed) != 2
		&& host_command(live, false, true, false, allowed) != 1
}

fn host_late(issued i64, other i64) bool
	ensures
		result
{
	return !host_event(true, false, issued, other, true)
		&& !host_event(false, true, issued, other, true)
		&& !host_event(true, true, issued, other, false)
		&& (issued == other || !host_event(true, true, issued, other, true))
}

fn host_unclosable(kind int, at int, index int, total int) bool
	ensures
		result
{
	return !host_close(kind, at, index, total, false)
		&& !host_close(2, at, at, total, true)
		&& !host_close(3, at, at, total, true)
}

fn host_nested_gesture(dx int, dy int, edge int, band bool) bool
	ensures
		result
{
	return host_swipe(false, true, true, dx, dy) == 0
		&& host_swipe(true, true, false, dx, dy) == 0
		&& host_drop(false, true, true, false, band, edge) == 0
		&& host_drop(true, false, true, false, band, edge) == 0
}

fn host_swipe_edges() bool
	ensures
		result
{
	return host_swipe(true, true, true, 60, 40) == 0
		&& host_swipe(true, true, true, 60, 39) == -1
		&& host_swipe(true, true, true, -60, -39) == 1
		&& host_swipe(true, true, true, -59, 0) == 0
}
