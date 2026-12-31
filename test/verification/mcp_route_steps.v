module contracts

fn route_pending_never_activated(allowed bool, same bool) bool
	ensures
		result
{
	pending := mcp_route_step(0, 2, true)
	return mcp_route_plan(pending, true, same, same, allowed) == 0
		&& mcp_route_recovery(pending, same) == 1
		&& !mcp_route_active(pending, same, 1, 1, allowed)
		&& mcp_route_step(pending, 7, true) == -1
}

fn route_old_life_never_written(phase int, same bool, allowed bool) bool
	ensures
		result
{
	return mcp_route_plan(phase, false, same, same, allowed) == 0
		&& mcp_route_step(phase, 6, false) == -1
		&& mcp_route_step(phase, 7, false) == -1
		&& mcp_route_step(phase, 8, false) == -1
}

fn route_only_file_keeper(editor bool, delegated bool) bool
	ensures
		result
{
	return !mcp_route_writer(1, editor, false, false, true, delegated)
		&& !mcp_route_writer(2, editor, false, false, true, false)
		&& !mcp_route_writer(3, editor, false, false, true, delegated)
		&& mcp_route_writer(2, editor, false, false, true, delegated) == delegated
}

fn route_unchanged_does_not_mark(allowed bool) bool
	ensures
		result
{
	return mcp_route_plan(3, true, true, true, allowed) == 1
		&& mcp_route_plan(3, true, false, true, false) == 3
		&& mcp_route_recovery(3, true) == 0
}

fn route_stale_file_restores_old(captured i64, current i64, grant bool) bool
	ensures
		result
{
	marked := mcp_route_step(3, 5, true)
	allowed := mcp_route_commit(marked, true, grant, true, captured, current)
	return (!allowed || (captured == current && current > 0 && grant))
		&& mcp_route_step(marked, 7, true) == 3
}

fn route_interrupted_write_closed(same bool, grant bool) bool
	ensures
		result
{
	marked := mcp_route_step(3, 5, true)
	written := mcp_route_step(marked, 6, true)
	return !mcp_route_active(marked, same, 1, 1, grant)
		&& !mcp_route_active(written, same, 1, 1, grant)
		&& mcp_route_recovery(written, same) == 2
		&& mcp_route_step(written, 7, true) == 3
}

fn route_unapproved_before_dispatch(phase int, generation i64, captured i64, matches bool) bool
	ensures
		result
{
	return !mcp_route_active(phase, matches, generation, captured, false)
		&& !mcp_route_active(phase, false, generation, captured, true)
		&& !mcp_route_commit(phase, true, false, false, captured, generation)
}

fn route_no_credential_after_move(was_web bool, web bool, same bool) bool
	ensures
		result
{
	return !mcp_route_keep(was_web, web, false) && !mcp_route_keep(was_web, false, same)
		&& !mcp_route_signin(true, true, web, false, false)
		&& !mcp_route_signin(true, true, web, same, true)
}

fn route_new_recovery_wins(failed bool, stopped bool) bool
	ensures
		result
{
	return !mcp_requeue(failed, true, stopped)
		&& !mcp_requeue(false, false, stopped)
		&& mcp_requeue(true, false, false)
}

fn route_waiter_never_runs(handed bool, cancelled bool) bool
	ensures
		result
{
	return !mcp_line_start(handed, true, false)
		&& !mcp_line_start(handed, cancelled, true)
		&& mcp_line_start(true, false, false)
}
