module contracts

fn page_link_settings_has_no_party_origin(drawing bool) bool
	ensures
		result
{
	settings := page_destination_face(2, drawing, false)
	ordinary := page_destination_face(5, drawing, false)
	return settings == 0 && ordinary == 0
}

fn page_link_drop_orphan_piece(supports bool) bool
	ensures
		result
{
	with_app := page_destination_face(1, true, supports)
	gone := page_destination_face(1, false, supports)
	return with_app == 2 && gone == 0
}

fn page_link_stale_frame(person bool, product bool, room bool, old i64, current i64) bool
	ensures
		result
{
	live := page_link_bound(true, person, product, room, old, current)
	push := page_link_step(live, false, false, false)
	local := page_link_step(live, true, true, false)
	return (old == current && person && product && room) || (push == 0 && local == 0)
}

fn page_link_replaced_sheet(sheet bool) bool
	ensures
		result
{
	redirect := page_link_step(true, false, true, sheet)
	provider := page_link_step(true, true, true, sheet)
	opened := page_link_step(true, false, false, sheet)
	return redirect == 3 && provider == 1 && ((opened == 3) == sheet)
}

fn page_link_foreign_prefix(known bool, modal bool, same bool) bool
	ensures
		result
{
	foreign := page_link_origin(true, false, true, false)
	blob := page_link_origin(false, true, true, true)
	return !page_link_address(foreign > 0, known, modal, same)
		&& !page_link_address(blob > 0, known, modal, same)
}

fn page_link_modal_exception(same bool) bool
	ensures
		result
{
	plain := page_link_address(true, false, false, same)
	overlay := page_link_address(true, false, true, same)
	return !plain && overlay == same
}

fn page_link_removed_app(loaded bool, on_path bool) bool
	ensures
		result
{
	absent := page_link_direct(on_path, loaded, false, true)
	withdrawn := page_link_direct(on_path, loaded, true, false)
	return !absent && !withdrawn
}

fn page_link_browser_owns_modified_click(modified bool, primary bool, download bool) bool
	ensures
		result
{
	follow := page_link_click(true, false, primary, modified, true, download, true, false, false)
	renew := page_link_reactivate(follow, true, false, true, true, true, true)
	return !renew || (primary && !download && !modified)
}

fn page_link_close_retires_both(generation i64) bool
	ensures
		result
{
	closed := page_link_bound(false, true, true, true, generation, generation)
	first := page_link_step(closed, false, true, true)
	last := page_link_step(closed, true, false, false)
	return first == 0 && last == 0
}

fn page_link_repeated_hello(current i64, stale i64, visible bool) bool
	ensures
		result
{
	applied := bridge_update(true, true, current, stale)
	settle := bridge_settle(true, false, applied, true)
	offer := page_link_bound(visible && !settle, true, true, true, current, current)
	return !offer && (stale > current || !applied)
}

fn page_link_hidden_session(changed bool, known bool, answered bool) bool
	ensures
		result
{
	return !bridge_preference(false, answered, changed)
		&& !bridge_capability(false, answered, known)
		&& !bridge_preference(true, false, changed)
		&& !bridge_capability(true, false, known)
}

fn page_link_paint_wait(current i64, next i64) bool
	ensures
		result
{
	taken := bridge_update(false, true, current, next)
	visible := bridge_settle(false, true, taken, true)
	passive := bridge_settle(false, true, taken, false)
	return visible == taken && !passive && (next > current || !visible)
}
