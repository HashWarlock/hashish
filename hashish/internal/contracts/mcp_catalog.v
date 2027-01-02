module contracts

// A busy lease covers the whole refresh or call, including its transport
// callbacks. An empty revision can never authorize use of a cached offer.
pub fn mcp_acquire(closed bool, busy bool, reading bool, present bool, matches bool) bool
	ensures
		result == (!closed && !busy && (!reading || (present && matches)))
		!result || (!busy && !closed)
{
	if closed || busy { return false }
	return !reading || (present && matches)
}

// Stages 0 new, 1 accepted initialize, 2 ready with tools, 3 without tools. Actions 1 initialize,
// 2 initialized notification, 3 list, 4 call. Recheck the same grant
// after the transport returns before releasing any result.
pub fn mcp_exchange(stage int, action int, current bool, server bool, tool bool) bool
	ensures
		result == (current && server && ((stage == 0 && action == 1)
			|| (stage == 1 && action == 2) || (stage == 2 && action == 3)
			|| (stage == 2 && action == 4 && tool)))
		!result || action != 4 || (current && server && tool && stage == 2)
{
	if !current || !server { return false }
	if stage == 0 { return action == 1 }
	if stage == 1 { return action == 2 }
	return stage == 2 && (action == 3 || (action == 4 && tool))
}

// The page count includes this reply. Bound wire work even for tools
// removed by policy. 0 refuses, 1 complete, 2 request the next page.
pub fn mcp_page(pages int, prior int, count int, bytes int, more bool, repeated bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (pages >= 1 && pages <= 16 && prior >= 0 && prior <= 256
			&& count >= 0 && count <= 256 - prior && bytes > 0 && bytes <= 1048576 && !more)
		(result == 2) == (pages >= 1 && pages < 16 && prior >= 0 && prior <= 256
			&& count >= 0 && count <= 256 - prior && bytes > 0 && bytes <= 1048576 && more && !repeated)
		result == 0 || (prior + count <= 256 && prior + count >= 0)
{
	if pages < 1 || pages > 16 || prior < 0 || prior > 256 || count < 0
		|| count > 256 - prior || bytes < 1 || bytes > 1048576 { return 0 }
	if !more { return 1 }
	if pages == 16 || repeated { return 0 }
	return 2
}

// 0 discard, 1 reuse an existing revision, 2 replace with a fresh one.
// A public name can stay the same while its raw server binding changes.
pub fn mcp_publish(current bool, grants bool, prior bool, identical bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!current || !grants)
		(result == 1) == (current && grants && prior && identical)
		(result == 2) == (current && grants && (!prior || !identical))
{
	if !current || !grants { return 0 }
	if prior && identical { return 1 }
	return 2
}

// A call uses the current host's private mapping. The wire never supplies
// the server, its credentials, or the target tool's original name.
pub fn mcp_dispatch(current bool, same_revision bool, listed bool, server bool, tool bool, valid bool) bool
	ensures
		result == (current && same_revision && listed && server && tool && valid)
		!result || (same_revision && listed && server && tool)
{
	if !current || !same_revision || !listed { return false }
	return server && tool && valid
}

// Stable namespace disambiguation. The longest tool name is 64 ASCII
// characters, including the separator and eight digits of the suffix.
pub fn mcp_prefix(length int, collision bool) int
	ensures
		result >= 0 && result <= 64
		(result == 0) == (length <= 0)
		collision || length <= 0 || length > 64 || result == length
		length <= 0 || (!collision && length <= 64) || result + 9 <= 64
		length > 55 || length <= 0 || result == length
		length <= 55 || (!collision && length <= 64) || result == 55
{
	if length <= 0 { return 0 }
	if length <= 55 || (!collision && length <= 64) { return length }
	return 55
}

// A missing tools capability is a valid connection with an empty catalog.
// A declared but malformed capability fails negotiation. Stage 3 is
// connected and cannot send list or call requests through mcp_exchange.
pub fn mcp_tool_stage(present bool, object_value bool, change_flag bool, boolean_flag bool) int
	ensures
		result == 0 || result == 2 || result == 3
		(result == 3) == !present
		(result == 2) == (present && object_value && (!change_flag || boolean_flag))
		(result == 0) == (present && (!object_value || (change_flag && !boolean_flag)))
{
	if !present { return 3 }
	if !object_value || (change_flag && !boolean_flag) { return 0 }
	return 2
}

// Only expose a name, its namespace or an earlier result when the same
// principal still has both script authority and the raw peer grants.
pub fn mcp_script_visible(live bool, same_scope bool, session bool, model bool, script bool, server bool, tool bool) bool
	ensures
		result == (live && same_scope && session && model && script && server && tool)
		!result || (same_scope && script && server && tool)
{
	if !live || !same_scope || !session || !model { return false }
	return script && server && tool
}

// First-connect states 0 absent or failed, 1 connecting, 2 listed.
// Decisions 0 unavailable, 1 record the first sleep, 2 keep the original
// deadline, 3 bind the actual listing. A wait can never extend its deadline.
pub fn mcp_wait(state int, now i64, until i64) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (state == 1 && now > 0 && until == 0)
		(result == 2) == (state == 1 && now > 0 && until > now)
		(result == 3) == (state == 2 && now > 0 && (until == 0 || until > now))
		!(until > 0 && now >= until) || result == 0
{
	if now < 1 || until < 0 || (until != 0 && now >= until) { return 0 }
	if state == 2 { return 3 }
	if state != 1 { return 0 }
	if until == 0 { return 1 }
	return 2
}

// Zero means no existing wait. A recorded deadline survives replay.
pub fn mcp_wait_until(at i64, existing i64) i64
	ensures
		existing == 0 || result == existing
		existing != 0 || at <= 0 || at > 9007199254680991 || result == at + 60000
		existing != 0 || (at > 0 && at <= 9007199254680991) || result == 0
{
	if existing != 0 { return existing }
	if at <= 0 || at > 9007199254680991 { return 0 }
	return at + 60000
}
