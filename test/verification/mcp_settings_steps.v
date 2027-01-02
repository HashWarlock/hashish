module contracts

fn mcp_editor_disclosure(file bool, login bool, source bool) bool
	ensures
		result
{
	viewer := mcp_settings_fields(false, false, source, file)
	read_only := mcp_settings_fields(true, true, source, file)
	return viewer == 0 && read_only <= 1
		&& mcp_settings_login(viewer, true, login, true) == 0
		&& mcp_settings_login(read_only, true, login, true) == 0
		&& mcp_settings_login(3, false, true, login) == 0
}

fn mcp_kept_address(alias int, login bool) bool
	ensures
		result
{
	kept := mcp_settings_fields(true, false, false, true)
	return mcp_settings_plan(kept, true, true, alias, 1) == -1
		&& mcp_settings_plan(kept, true, true, 1, 0) == 1
		&& mcp_settings_login(kept, true, true, login) == 1
		&& mcp_settings_login(kept, true, false, true) == 2
}

fn mcp_follow_untouched_address(equal bool, same bool) bool
	ensures
		result
{
	route := mcp_settings_field(false, equal, same)
	alias := mcp_settings_field(true, false, true)
	return mcp_settings_plan(3, true, true, alias, route) == 1
		&& mcp_settings_plan(3, true, true, 0, route) == 0
		&& mcp_settings_field(true, true, same) == 0
}

fn mcp_validate_before_either(alias int, route int, live bool) bool
	ensures
		result
{
	conflict := mcp_settings_field(true, false, false)
	return mcp_settings_plan(3, live, false, alias, route) == -1
		&& mcp_settings_plan(3, live, true, alias, conflict) == -1
		&& mcp_settings_plan(3, false, true, alias, route) == -1
}

fn mcp_retry_only_unwritten_route(live bool, unchanged bool) bool
	ensures
		result
{
	first := mcp_settings_plan(3, true, true, 1, 1)
	retry := mcp_settings_plan(3, true, true, mcp_settings_field(true, true, false), 1)
	return first == 3 && retry == 2 && !mcp_settings_second(first, false, live, unchanged)
		&& mcp_settings_second(retry, false, true, true)
		&& !mcp_settings_second(first, true, false, unchanged)
		&& !mcp_settings_second(first, true, live, false)
}

fn mcp_no_stale_selection(issued i64, now i64, allowed bool) bool
	ensures
		result
{
	return !mcp_selection_current(issued, now, true, false, allowed)
		&& !mcp_selection_current(issued, now, false, true, allowed)
		&& !mcp_selection_current(issued, 0, true, true, allowed)
		&& (issued == now || !mcp_selection_current(issued, now, true, true, allowed))
}

fn mcp_no_draft_execution(work bool, matches int) bool
	ensures
		result
{
	return !mcp_settings_registered(0, true, false, work)
		&& !mcp_settings_registered(2, true, true, work)
		&& !mcp_settings_registered(matches, false, true, work)
		&& !mcp_settings_registered(matches, true, true, false)
}

fn mcp_settings_no_replay(issued i64, now i64) bool
	ensures
		result
{
	return !mcp_settings_post(false, true, true, true, issued, now)
		&& !mcp_settings_post(true, false, true, true, issued, now)
		&& !mcp_settings_post(true, true, false, true, issued, now)
		&& !mcp_settings_post(true, true, true, false, issued, now)
		&& !mcp_settings_post(true, true, true, true, issued, 0)
}
