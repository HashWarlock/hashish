module contracts

fn source_only_at_makers_address(g i64, maker bool, current bool) bool
	ensures
		result
{
	return !mcp_source_make(true, true, true, false, true, current, g)
		&& !mcp_source_make(true, true, true, maker, true, false, g)
		&& !mcp_source_make(true, true, true, maker, false, true, g)
		&& !mcp_source_make(true, false, true, maker, true, current, g)
}

fn source_restore_after_archive(allowed bool) bool
	ensures
		result
{
	return mcp_source_plan(3, true, false, true, true, false, allowed) == 1
		&& mcp_source_plan(3, true, true, true, true, false, true) == 6
		&& mcp_source_plan(3, false, true, true, true, false, allowed) == 0
}

fn source_policy_reversal() bool
	ensures
		result
{
	return mcp_source_plan(3, true, true, true, true, false, false) == 5
		&& mcp_source_plan(3, true, true, true, true, true, false) == 4
		&& mcp_source_plan(2, true, true, true, true, false, true) == 1
}

fn source_no_credential_transfer(g i64, later i64) bool
	ensures
		result
{
	return !mcp_source_session(true, true, true, false, true, g, g)
		&& !mcp_source_session(false, true, true, true, true, g, g)
		&& !mcp_source_session(true, true, true, true, false, g, g)
		&& (g == later || !mcp_source_session(true, true, true, true, true, later, g))
}

fn source_no_takeover(g i64, current i64) bool
	ensures
		result
{
	return !mcp_source_write(true, false, true, true, true, g, current)
		&& !mcp_source_write(false, true, true, true, true, g, current)
		&& (g == current || !mcp_source_write(true, true, true, true, true, g, current))
		&& !mcp_source_write(true, true, true, true, false, g, current)
}

fn source_delete_retry(phase int) bool
	ensures
		result
{
	closed := mcp_source_delete(3, true, true, false)
	return closed == 4 && mcp_source_delete(closed, true, true, true) == 0
		&& mcp_source_delete(phase, false, true, true) == -1
		&& mcp_source_plan(closed, true, true, true, true, false, true) == 0
}

fn source_sweep_preserves_inflight() bool
	ensures
		result
{
	return !mcp_slot_collect(true, true, true, 2) && !mcp_slot_collect(true, true, true, 3)
		&& mcp_slot_collect(true, false, true, 3) && mcp_slot_collect(true, true, false, 3)
		&& mcp_slot_collect(true, true, true, 4) && mcp_slot_collect(false, true, true, 3)
}
