module contracts

// A partial, looping or out-of-budget listing never grants a ticket.
pub fn mcp_listing_step(page int, prior int, count int, bytes int, more bool, repeated bool, live bool) int
	ensures
		result == 0 || (live && !more && page > 0 && page <= 16 && prior >= 0
			&& count >= 0 && prior + count <= 256 && bytes >= 1 && bytes <= 1048576)
		result == 0 || result == 2
{
	next := mcp_page(page,prior,count,bytes,more,repeated)
	return mcp_publish(next == 1,live,false,false)
}

pub fn mcp_relist_step(held bool, current bool, unchanged bool, listed bool, permitted bool, valid bool) bool
	ensures
		result == (held && current && unchanged && listed && permitted && valid)
{
	begun := mcp_acquire(false,false,true,held,true)
	fresh := mcp_publish(current,permitted,held,unchanged)
	offered := mcp_dispatch(begun,fresh == 1,listed,held,permitted,valid)
	return mcp_exchange(2,4,current,held,offered)
}

// A previously admitted request cannot make a revoked or invalidated
// reply observable. An already completed transport is never retried.
pub fn mcp_reply_step(granted bool, active bool, server bool, tool bool, changed bool) bool
	ensures
		result == (granted && active && server && tool && !changed)
{
	admitted := mcp_exchange(2,4,true,true,granted)
	received := mcp_exchange(2,4,active && !changed,server,tool)
	return mcp_dispatch(received,!changed,admitted,server,tool,true)
}

pub fn mcp_handshake_step(stage int, authorized bool, confirmed bool) bool
	ensures
		result == (stage == 0 && authorized && confirmed)
{
	first := mcp_exchange(stage,1,true,authorized,false)
	second := mcp_exchange(1,2,first,confirmed,false)
	return mcp_exchange(2,3,second,confirmed,false)
}

// No subsequent grant, notification or fabricated tool can promote a
// connection with no advertised tools to a tool transport.
pub fn mcp_without_tools_step(action int, current bool, server bool, tool bool) bool
	ensures
		!result
{
	stage := mcp_tool_stage(false, false, false, false)
	return mcp_exchange(stage, action, current, server, tool)
}

pub fn mcp_malformed_tools_step(object_value bool, flag_present bool, flag_boolean bool) bool
	ensures
		result == (object_value && (!flag_present || flag_boolean))
{
	stage := mcp_tool_stage(true, object_value, flag_present, flag_boolean)
	return mcp_exchange(stage, 3, true, true, false)
}

pub fn mcp_tools_grant_step(present bool, server bool, grant bool, current bool) bool
	ensures
		result == (present && server && grant && current)
{
	stage := mcp_tool_stage(present, true, false, false)
	return mcp_exchange(stage, 4, current, server, grant)
}

// Even after discovery, dispatch fails on a changed listing or a revoked
// grant at the second check.
pub fn mcp_script_step(current bool, same bool, enabled bool, granted bool, server bool, tool bool,
	revoked bool, changed bool) bool
	ensures
		result == (current && same && enabled && granted && server && tool && !revoked && !changed)
		!result || (same && !revoked && !changed)
{
	shown := mcp_script_visible(current, same, enabled, enabled, granted, server, tool)
	live := mcp_script_visible(current && !changed, same, enabled, enabled, granted && !revoked, server, tool)
	return mcp_dispatch(live, !changed, shown, server, tool, same)
}

// Restoring a sleeping call cannot start the clock over, even when a
// connection finishes exactly at the original minute boundary.
pub fn mcp_wait_restart_step(start i64, resumed i64, state int) int
	requires
		start > 0 && start <= 9007199254680991 && resumed >= start
	ensures
		result == 0 || result == 2 || result == 3
		(result == 3) == (state == 2 && resumed < start + 60000)
		(result == 2) == (state == 1 && resumed < start + 60000)
{
	deadline := mcp_wait_until(start, 0)
	restored := mcp_wait_until(resumed, deadline)
	return mcp_wait(state, resumed, restored)
}
