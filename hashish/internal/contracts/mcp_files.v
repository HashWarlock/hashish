module contracts

// Pi MCP files (MIT, docs/vroom/PI-LICENSE). A partial write preserves
// the other switch. Only the policy authority can change a lock.
pub fn mcp_file_value(old bool, present bool, value bool) bool
	ensures
		present || result == old
		!present || result == value
{
	if !present { return old }
	return value
}

// 0 refuse, 1 unchanged, 2 replace. Caller must still hold the exact
// grant generation and the row it inspected when preparing the write.
pub fn mcp_file_write(granted bool, current bool, policy bool, locked bool, next_lock bool, changed bool) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (granted && current)
		policy || !locked || !changed || result == 0
		policy || locked == next_lock || result == 0
		(result == 2) == (granted && current && (policy || !locked) && (policy || next_lock == locked) && (changed || next_lock != locked))
		(result == 1) == (granted && current && !changed && next_lock == locked)
{
	if !granted || !current { return 0 }
	if !policy && (locked != next_lock || (locked && changed)) { return 0 }
	if !changed && locked == next_lock { return 1 }
	return 2
}

// An override is a switch for an existing machine entry. It can never
// replace its transport or bring a disabled file back into scope.
pub fn mcp_file_enabled(machine bool, project bool, from_machine bool, enabled bool, has_override bool, value bool) bool
	ensures
		!result || (from_machine && machine) || (!from_machine && project)
		from_machine || result == (project && enabled)
		!from_machine || !machine || !project || !has_override || result == value
		!from_machine || (project && has_override) || result == (machine && enabled)
{
	if !from_machine { return project && enabled }
	if !machine { return false }
	if project && has_override { return value }
	return enabled
}

// Settings takes precedence over a file server by URL. No provisional
// connection can be made while the set of claimed destinations is unknown.
pub fn mcp_file_peer(registered bool, enabled bool, http bool, known bool, taken bool) bool
	ensures
		result == (registered && enabled && (!http || (known && !taken)))
		!result || (registered && enabled)
		!result || !http || (known && !taken)
{
	if !registered || !enabled { return false }
	if !http { return true }
	return known && !taken
}

// The host's monotonically increasing location generation covers work
// membership, files, Settings keys and sign-in ownership. A second lease
// check prevents an in-flight result escaping after unload or replacement.
pub fn mcp_file_live(active bool, same_policy bool, grant i64, current_grant i64, source i64, now i64) bool
	ensures
		result == (active && same_policy && grant > 0 && current_grant == grant && source > 0 && now == source)
		!result || (grant > 0 && source > 0)
		!result || (active && same_policy)
		!result || (grant == current_grant && source == now)
{
	return active && same_policy && grant > 0 && current_grant == grant && source > 0 && now == source
}

// 0 reject, 1 retain, 2 rebuild. Calls may never start a fresh peer
// after the files changed or a previous invocation lost its response.
pub fn mcp_file_route(refresh bool, live bool, loaded bool, matches bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (live && refresh && !loaded)
		result != 1 || (live && loaded)
		!refresh || !live || result > 0
		refresh || (result == 1) == (live && loaded && matches)
{
	if !live { return 0 }
	if !loaded { return if refresh { 2 } else { 0 } }
	if !refresh && !matches { return 0 }
	return 1
}

// A worker reports only for its own session. A person or the server
// reads only through a live role grant. These operations are disjoint.
pub fn mcp_file_role(write bool, worker bool, reader bool, own bool, epoch i64, current i64) bool
	ensures
		result == (epoch > 0 && epoch == current && ((write && worker && own && !reader) || (!write && reader && !worker)))
		!result || epoch == current
		!result || !write || (own && worker)
		!result || write || !worker
{
	if epoch <= 0 || current != epoch { return false }
	if write { return worker && own && !reader }
	return reader && !worker
}

pub fn mcp_file_report(held bool, same_worker bool, same_offer bool, same_board bool, live bool) bool
	ensures
		result == (held && same_worker && same_offer && same_board && live)
		!result || (held && same_worker && live)
		!result || (same_offer && same_board)
{
	return held && same_worker && same_offer && same_board && live
}
