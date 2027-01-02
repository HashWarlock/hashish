module contracts

pub fn guard_never_joins_ambient(owner int, group int) bool
	ensures
		owner == group || result
{
	return !mcp_guard_owner(owner, group, true, true, true)
}

pub fn guard_requires_private_channels(owner int) bool
	ensures
		result
{
	return !mcp_guard_owner(owner, owner, false, true, true)
		&& !mcp_guard_owner(owner, owner, true, false, true)
		&& !mcp_guard_owner(owner, owner, true, true, false)
}

pub fn guard_not_ready_on_late_ack(limit int) bool
	ensures
		result
{
	return mcp_guard_ready(true, true, 1, limit, limit) == 0
		&& mcp_guard_ready(false, true, 1, 0, limit) == 0
		&& mcp_guard_ready(true, true, 2, 0, limit) == 0
}

pub fn guard_ack_then_crash() bool
	ensures
		result
{
	return mcp_guard_ready(true, true, 0, 0, 5000) == 1
		&& mcp_guard_ready(true, true, 1, 1, 5000) == 2
		&& mcp_guard_disconnect(true, true, -1, true) == 1
		&& mcp_guard_disconnect(true, true, 0, true) == 2
}

pub fn guard_error_and_unexpected_input() bool
	ensures
		result
{
	return mcp_guard_disconnect(true, true, -1, false) == 2
		&& mcp_guard_disconnect(true, true, 1, false) == 2
		&& mcp_guard_disconnect(true, false, 0, false) == 0
		&& mcp_guard_disconnect(false, true, 0, false) == 0
}

pub fn guard_no_reuse(pid int) bool
	ensures
		result
{
	return !mcp_guard_signal(0, true) && !mcp_guard_signal(1, true)
		&& !mcp_guard_signal(pid, false)
}
