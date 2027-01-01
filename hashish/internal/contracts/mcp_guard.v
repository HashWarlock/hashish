module contracts

// Private control link for an MCP process group. Only a new group leader
// on the launcher's two pipes can acknowledge ownership.
pub fn mcp_guard_owner(pid int, group int, reader bool, writer bool, handshake bool) bool
	ensures
		result == (pid > 1 && pid == group && reader && writer && handshake)
		!result || (pid == group && pid > 1)
{
	return pid > 1 && pid == group && reader && writer && handshake
}

// 0 refuse, 1 wait, 2 ready. A truncated, late or extra acknowledgement
// cannot authorize a launch. Only the current supervisor holds the link.
pub fn mcp_guard_ready(live bool, valid bool, received int, elapsed i64, limit int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (live && valid && received == 0 && elapsed >= 0 && elapsed < limit)
		(result == 2) == (live && valid && received == 1 && elapsed >= 0 && elapsed < limit)
{
	if !live || !valid || received < 0 || received > 1 || elapsed < 0 || elapsed >= limit { return 0 }
	return if received == 0 { 1 } else { 2 }
}

// 0 stop without signalling, 1 retry an interrupted read, 2 end this
// group. After acknowledgement any byte, EOF or other error ends it.
pub fn mcp_guard_disconnect(armed bool, same_group bool, count int, interrupted bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!armed || !same_group)
		(result == 1) == (armed && same_group && count < 0 && interrupted)
		(result == 2) == (armed && same_group && (count >= 0 || !interrupted))
{
	if !armed || !same_group { return 0 }
	if count < 0 && interrupted { return 1 }
	return 2
}

// A positive child identifier remains reserved with WNOWAIT. No
// externally supplied process ID can be selected for group teardown.
pub fn mcp_guard_signal(pid int, reserved bool) bool
	ensures
		result == (pid > 1 && reserved)
{
	return pid > 1 && reserved
}
