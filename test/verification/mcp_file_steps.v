module contracts

fn mcp_file_partial(machine bool, project bool, value bool) bool
	ensures
		result
{
	return mcp_file_value(machine, false, !machine) == machine
		&& mcp_file_value(project, true, value) == value
}

fn mcp_file_lock_survives(machine bool, change bool) bool
	ensures
		result
{
	return mcp_file_write(true, true, true, false, true, change) == 2
		&& mcp_file_write(true, true, false, true, true, true) == 0
		&& mcp_file_write(true, true, false, true, false, machine) == 0
		&& mcp_file_write(true, true, true, true, true, true) == 2
}

fn mcp_file_late_policy(admin bool, locked bool, value bool) bool
	ensures
		result
{
	return mcp_file_write(true, false, admin, locked, value, true) == 0
		&& mcp_file_write(false, true, admin, locked, value, true) == 0
}

fn mcp_file_disabled(project bool, picked bool, enabled bool, override_on bool) bool
	ensures
		result
{
	return !mcp_file_enabled(false, project, true, enabled, picked, override_on)
		&& !mcp_file_enabled(true, false, false, enabled, picked, override_on)
		&& !mcp_file_enabled(true, true, true, enabled, true, false)
}

fn mcp_file_held(known bool, taken bool, http bool) bool
	ensures
		result
{
	return !mcp_file_peer(true, true, true, false, taken)
		&& !mcp_file_peer(true, true, true, known, true)
		&& !mcp_file_peer(false, true, http, known, taken)
		&& !mcp_file_peer(true, false, http, known, taken)
}

fn mcp_file_unloaded(grant i64, source i64, other i64) bool
	ensures
		result
{
	return !mcp_file_live(false, true, grant, grant, source, source)
		&& !mcp_file_live(true, false, grant, grant, source, source)
		&& (!mcp_file_live(true, true, grant, other, source, source) || grant == other)
		&& (!mcp_file_live(true, true, grant, grant, source, other) || source == other)
}

fn mcp_file_no_replay(loaded bool, matches bool) bool
	ensures
		result
{
	return mcp_file_route(false, false, loaded, matches) == 0
		&& mcp_file_route(false, true, false, matches) == 0
		&& mcp_file_route(false, true, loaded, false) == 0
		&& mcp_file_route(true, true, false, matches) == 2
}

fn mcp_file_separate_roles(epoch i64, current i64, worker bool, reader bool, own bool) bool
	ensures
		result
{
	return !mcp_file_role(true, worker, reader, false, epoch, current)
		&& !mcp_file_role(false, true, reader, own, epoch, current)
		&& !(mcp_file_role(true, worker, reader, own, epoch, current) && mcp_file_role(false, worker, reader, own, epoch, current))
}

fn mcp_file_no_orphan(held bool, worker bool, live bool) bool
	ensures
		result
{
	return !mcp_file_report(false, worker, true, true, live)
		&& !mcp_file_report(held, false, true, true, live)
		&& !mcp_file_report(held, worker, false, true, live)
		&& !mcp_file_report(held, worker, true, false, live)
		&& !mcp_file_report(held, worker, true, true, false)
}
