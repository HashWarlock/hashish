module contracts

// Pi MCP files-kind and files-agent-tools (MIT, docs/vroom/PI-LICENSE).
// Rank 1 viewer, 2 participant, 3 editor, 4 admin. Workers cannot
// exercise a person's authority, even with an Admin role.
pub fn mcp_workspace_allowed(rank int, person bool, agent bool, write bool, credential bool, locked bool) bool
	ensures
		result == (rank >= 1 && rank <= 4 && person != agent && (!credential || (person && write)) && (!write || (!locked && (rank == 4 || (rank == 3 && person)))))
		!credential || !result || (person && write && !locked)
		!write || !result || (!locked && (rank == 4 || (rank == 3 && person)))
		!agent || !write || !result || rank == 4
		!person || agent || rank != 3 || locked || !write || result
		write || credential || result == (rank >= 1 && rank <= 4 && person != agent)
{
	if rank < 1 || rank > 4 || person == agent { return false }
	if credential && (!person || !write) { return false }
	if !write { return true }
	return !locked && (rank == 4 || (person && rank == 3))
}

// A nearer setting shadows the product, except when the product is
// locked. Never apply a patch to a missing or different record.
pub fn mcp_workspace_change(make bool, local bool, locked bool, match_id bool, current bool, allowed bool, changed bool) int
	ensures
		result >= 0 && result <= 3
		result == 0 || (!locked && current && allowed && make != local)
		(result == 3) == (make && !local && !locked && current && allowed)
		(result == 2) == (!make && local && !locked && current && allowed && match_id && changed)
		(result == 1) == (!make && local && !locked && current && allowed && match_id && !changed)
{
	if locked || !current || !allowed || make == local { return 0 }
	if make { return 3 }
	if !match_id { return 0 }
	if !changed { return 1 }
	return 2
}

// A durable code journal may replay a read, never a make or configure.
pub fn mcp_workspace_replay(op int) bool
	ensures
		result == (op == 2)
{
	return op == 2
}

pub fn mcp_workspace_grant(issued i64, current i64, root i64, now i64, same_role bool) bool
	ensures
		result == (issued > 0 && issued == current && root > 0 && root == now && same_role)
		!result || (current > 0 && now > 0)
{
	return issued > 0 && issued == current && root > 0 && root == now && same_role
}


// Native credentials are staged in the inactive slot. Only a verified
// selector makes a slot current. 0 means signed out.
pub fn mcp_next_slot(selected int, remove bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!remove && (selected == 0 || selected == 2))
		(result == 2) == (!remove && selected == 1)
		!remove || result == 0
		(selected >= 0 && selected <= 2) || result == 0
{
	if remove || selected < 0 || selected > 2 { return 0 }
	if selected == 1 { return 2 }
	return 1
}

pub fn mcp_promote_slot(selected int, candidate int, remove bool, current bool, grant bool, verified bool) bool
	ensures
		result == (current && grant && verified && selected >= 0 && selected <= 2 && ((remove && candidate == 0) || (!remove && ((selected == 1 && candidate == 2) || (selected != 1 && candidate == 1)))))
		!result || (selected >= 0 && selected <= 2)
		!result || (remove == (candidate == 0))
		!result || remove || (candidate != selected && candidate > 0 && candidate <= 2)
{
	return current && grant && verified && selected >= 0 && selected <= 2
		&& candidate == mcp_next_slot(selected, remove)
}

pub fn mcp_slot_cleanup(selected int, slot int) bool
	ensures
		!result || (slot != selected && slot > 0 && slot <= 2)
		result == (selected >= 0 && selected <= 2 && slot >= 1 && slot <= 2 && slot != selected)
{
	return selected >= 0 && selected <= 2 && slot >= 1 && slot <= 2 && slot != selected
}

// 0 unavailable, 1 usable, 2 attempt rotation, 3 require sign-in.
// A stale challenge cannot refresh or discard a replacement grant.
pub fn mcp_renewal(current bool, present bool, expires i64, now i64, rejected bool, refresh bool) int
	ensures
		result >= 0 && result <= 3
		!current || now <= 0 || expires < 0 || result != 0
		result == 0 || (current && now > 0 && expires >= 0)
		result != 1 || (present && !rejected && (expires == 0 || expires > now))
		(result == 2) == (current && present && now > 0 && expires >= 0 && refresh && (rejected || (expires > 0 && expires <= now)))
		(result == 3) == (current && now > 0 && expires >= 0 && (!present || (!refresh && (rejected || (expires > 0 && expires <= now)))))
		!rejected || result != 1
{
	if !current || now <= 0 || expires < 0 { return 0 }
	if !present { return 3 }
	if !rejected && (expires == 0 || expires > now) { return 1 }
	if !refresh { return 3 }
	return 2
}
