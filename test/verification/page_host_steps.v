module contracts

fn page_cold_path(loading bool, pending bool, denied bool) bool
	ensures
		result
{
	moved := page_route_location(true, pending, denied, false, false, loading)
	gone := page_route_location(false, false, true, false, false, loading)
	return moved == 0 && gone == 0
}

fn page_back_from_move(loading bool) bool
	ensures
		result
{
	first := page_route_location(true, false, false, true, false, false)
	next := page_route_location(true, false, false, false, first == 2, loading)
	after_reload := page_route_location(true, false, false, false, false, loading)
	return first == 2 && next == (if loading { 1 } else { 3 }) && after_reload == 0
}

fn page_stale_address(allowed bool, push bool) bool
	ensures
		result
{
	stale := page_route_keep(true, false, true, false, false, true)
	rewrite := page_step_authorized(allowed, !stale, push)
	return rewrite == (allowed && push)
}

fn page_mixed_faces(origin bool, settings bool, piece bool, arrival bool) bool
	ensures
		result
{
	conflict := page_route_choices(arrival, true, true, origin, settings, piece)
	from_piece := page_route_choices(true, false, false, true, settings, true)
	from_app := page_route_choices(true, true, false, true, settings, piece)
	return !conflict && !from_piece && !from_app
}

fn page_tab_no_substitute(workspace bool, thing bool) bool
	ensures
		result
{
	can_settings := page_route_settings(true, workspace, thing)
	fallback := page_tab_draw(false, true, false, true, false, can_settings)
	switched := page_tab_draw(true, false, false, true, false, can_settings)
	return fallback == 0 && switched == 0
}

fn page_held_app_removed(pending bool, same bool, denied bool, generation i64) bool
	ensures
		result
{
	kept := page_route_keep(pending, denied, true, same, false, false)
	delivered := page_host_deliver(kept, true, true, generation, generation)
	return !kept && !delivered
}

fn page_loss_during_draw(generation i64, after i64, same bool, member bool) bool
	ensures
		result
{
	held := page_route_keep(true, false, true, false, false, true)
	delivered := page_host_deliver(held, same, member, generation, after)
	rewrite := page_step_authorized(delivered, true, false)
	return !rewrite || (generation == after && after > 0 && member && same)
}

fn page_retire_part(visible bool, standard bool, offered bool) bool
	ensures
		result
{
	first := page_part_action(visible, true, standard, true, offered)
	then := page_part_action(first != 0, false, standard, true, offered)
	return then == 0
}

fn page_deferred_correction(same bool) bool
	ensures
		result
{
	deferred := page_correction_due(true, same, false, false)
	due := page_correction_due(true, true, true, deferred)
	repeated := page_correction_due(true, true, true, due)
	return !deferred && due && !repeated
}
