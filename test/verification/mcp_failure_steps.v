module contracts

fn failure_http_status_is_scoped(status int, family int) bool
	ensures
		result
{
	return (mcp_failure_reason(2, status, false, family, false) == 2) == (status >= 400)
		&& mcp_failure_reason(1, status, true, family, false) == 1
}

fn failure_process_exit_is_distinct(family int) bool
	ensures
		result
{
	return mcp_failure_reason(6, 0, true, family, true) == 6
		&& mcp_failure_reason(6, 0, false, family, true) == 1
		&& mcp_failure_reason(0, 0, false, 3, false) == 9
}

fn failure_status_resets(had_error bool) bool
	ensures
		result
{
	return !mcp_show_failure(true, had_error) && !mcp_show_failure(false, false)
		&& mcp_show_failure(false, true)
}
