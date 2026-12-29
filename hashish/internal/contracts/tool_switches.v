module contracts

// Rungs follow Pi's order, viewer = 1 through admin = 4. The host's
// approval is scoped to the principal, action, tool and current product.
// 1 read, 2 create, 3 change, 4 remove, 5 offer or invoke.
pub fn tool_family_access(op int, role int, agent bool, live bool, approved bool, cancelled bool,
	nearest bool, managed bool) bool
	ensures
		!result || (role >= 1 && role <= 4 && live && approved && !cancelled && op >= 1 && op <= 5)
		!result || op != 5 || (agent && nearest)
		!result || op <= 1 || op >= 5 || ((!agent && role >= 3) || (agent && role == 4 && managed && nearest))
		result == (role >= 1 && role <= 4 && live && approved && !cancelled &&
			(op == 1 || (op == 5 && agent && nearest) || (op >= 2 && op <= 4 &&
			((!agent && role >= 3) || (agent && role == 4 && managed && nearest)))))
{
	if role < 1 || role > 4 || !live || !approved || cancelled { return false }
	if op == 1 { return true }
	if op == 5 { return agent && nearest }
	if op < 2 || op > 4 { return false }
	return if agent { role == 4 && managed && nearest } else { role >= 3 }
}

// A locked disabled field may be written back unchanged. Limit changes
// preserve the field. Cancellation and revocation are checked at commit.
pub fn tool_change_commit(allowed bool, locked bool, changed bool, coding bool,
	lines int, bytes int) bool
	ensures
		result == (allowed && (!locked || !changed) &&
			((coding && lines >= 100 && lines <= 100000 && bytes >= 4096 && bytes <= 10485760)
			|| (!coding && lines == 0 && bytes == 0)))
		!result || !locked || !changed
		!result || coding || (lines == 0 && bytes == 0)
{
	if !allowed || (locked && changed) { return false }
	if !coding { return lines == 0 && bytes == 0 }
	return lines >= 100 && lines <= 100000 && bytes >= 4096 && bytes <= 10485760
}

// Fold a single switch into the latest committed set inside the writer.
// Other switches are frame conditions, including manage.
pub fn tool_switch_member(disabled bool, target bool, on bool) bool
	ensures
		result == ((target && !on) || (!target && disabled))
		target || result == disabled
{
	return if target { !on } else { disabled }
}

// A removed and remade thing has a different incarnation. "models" is
// offered when either model switch is on. Every other tool has one switch.
pub fn tool_switch_call(access bool, present bool, issued int, current int, recognized bool,
	first bool, either bool, second bool) bool
	ensures
		result == (access && present && issued > 0 && issued == current && recognized &&
			(first || (either && second)))
		!result || (access && present && recognized && issued > 0 && issued == current)
		!result || either || first
		!result || first || second
{
	if !access || !present || issued <= 0 || issued != current || !recognized { return false }
	return first || (either && second)
}
