module contracts

fn mcp_admin_only_changes(rank int, locked bool) bool
	ensures
		result
{
	return mcp_workspace_allowed(rank, false, true, true, false, locked) == (rank == 4 && !locked)
		&& !mcp_workspace_allowed(rank, false, true, true, true, locked)
}

fn mcp_editor_can_sign(locked bool) bool
	ensures
		result
{
	return mcp_workspace_allowed(3, true, false, true, true, locked) == !locked
		&& !mcp_workspace_allowed(2, true, false, true, true, locked)
}

fn mcp_late_editor_withdrawal(current bool, allowed bool, matches bool, changed bool) bool
	ensures
		result
{
	return mcp_workspace_change(false, true, true, matches, current, allowed, changed) == 0
		&& mcp_workspace_change(false, true, false, matches, false, allowed, changed) == 0
		&& mcp_workspace_change(false, true, false, matches, current, false, changed) == 0
}

fn mcp_inherited_create(locked bool, local bool) bool
	ensures
		result
{
	return (mcp_workspace_change(true, local, locked, false, true, true, false) == 3) == (!locked && !local)
		&& mcp_workspace_change(false, false, locked, true, true, true, true) == 0
}

fn mcp_workspace_reopen(op int, a i64, b i64) bool
	ensures
		result
{
	return (!mcp_workspace_replay(op) || op == 2)
		&& (!mcp_workspace_grant(a, b, 1, 1, true) || a == b)
		&& !mcp_workspace_grant(1, 1, a, b, false)
}

fn mcp_unselected_cleanup(selected int) bool
	requires
		selected >= 0 && selected <= 2
	ensures
		result
{
	next := mcp_next_slot(selected, false)
	return mcp_slot_cleanup(selected, next) && !mcp_slot_cleanup(selected, selected)
		&& !mcp_slot_cleanup(next, next) && mcp_promote_slot(selected, next, false, true, true, true)
}

fn mcp_withdrawn_selection(old int, next int, remove bool) bool
	ensures
		result
{
	return !mcp_promote_slot(old, next, remove, true, false, true)
		&& !mcp_promote_slot(old, next, remove, false, true, true)
		&& !mcp_promote_slot(old, next, remove, true, true, false)
}

fn mcp_signed_out(selected int) bool
	requires
		selected >= 0 && selected <= 2
	ensures
		result
{
	next := mcp_next_slot(selected, true)
	return mcp_promote_slot(selected, next, true, true, true, true)
		&& mcp_slot_cleanup(next, 1) && mcp_slot_cleanup(next, 2)
}

fn mcp_stale_rejection(expires i64, now i64, refresh bool) bool
	ensures
		result
{
	return mcp_renewal(false, true, expires, now, true, refresh) == 0
		&& mcp_renewal(true, true, expires, now, true, false) != 1
		&& mcp_renewal(true, true, expires, now, true, true) != 1
}

fn mcp_renew_before_use(expires i64, now i64) bool
	requires
		expires > 0 && now > 0
	ensures
		result
{
	return (mcp_renewal(true, true, expires, now, false, true) == 2) == (expires <= now)
		&& mcp_renewal(true, true, expires, now, true, true) == 2
		&& mcp_renewal(true, true, expires, now, true, false) == 3
}
