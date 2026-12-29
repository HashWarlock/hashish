module contracts

// Two people flip different switches. Both changes survive either order.
fn tool_switch_interleaving(a bool, b bool, first_on bool, second_on bool) bool
	ensures
		result
{
	x := tool_switch_member(tool_switch_member(a, true, first_on), false, second_on)
	y := tool_switch_member(tool_switch_member(b, false, first_on), true, second_on)
	rx := tool_switch_member(tool_switch_member(a, false, second_on), true, first_on)
	ry := tool_switch_member(tool_switch_member(b, true, second_on), false, first_on)
	return x == rx && y == ry && x != first_on && y != second_on
}

fn tool_call_after_reload(live bool, cancelled bool, nearest bool, approved bool, epoch int,
	first bool, second bool) bool
	ensures
		result == (live && !cancelled && nearest && approved && epoch == 1 && (first || second))
{
	before := tool_family_access(5, 1, true, true, true, false, true, true)
	offered := tool_switch_call(before, true, 1, 1, true, true, true, true)
	after := tool_family_access(5, 1, true, live, approved, cancelled, nearest, true)
	return offered && tool_switch_call(after, true, 1, epoch, true, first, true, second)
}

fn tool_management_revoked(role int, nearest bool, locked bool, managed bool, cancelled bool) bool
	ensures
		result == (role == 4 && nearest && !locked && managed && !cancelled)
{
	first := tool_family_access(3, role, true, true, true, false, true, true)
	last := tool_family_access(3, role, true, true, true, cancelled, nearest, managed)
	return first && tool_change_commit(last, locked, true, true, 2000, 51200)
}

fn tool_locked_configure(lines int, bytes int, same bool) bool
	ensures
		result == (same && lines >= 100 && lines <= 100000 && bytes >= 4096 && bytes <= 10485760)
{
	grant := tool_family_access(3, 3, false, true, true, false, false, false)
	return tool_change_commit(grant, true, !same, true, lines, bytes)
}
