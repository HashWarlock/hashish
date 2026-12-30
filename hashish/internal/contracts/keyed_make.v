module contracts

// A per-item queue holds its head until it either finishes or leaves.
// 0 refuse, 1 own, 2 wait. Positions are zero based.
pub fn keyed_claim(running bool, cancelled bool, position int, depth int) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!running || cancelled || position < 0 || position >= depth)
		(result == 1) == (running && !cancelled && position == 0 && depth > 0)
		(result == 2) == (running && !cancelled && position > 0 && position < depth)
{
	if !running || cancelled || position < 0 || position >= depth { return 0 }
	if position == 0 { return 1 }
	return 2
}

// Only a departing head can hand its claim to a successor.
pub fn keyed_handoff(position int, depth int) bool
	ensures
		result == (position == 0 && depth > 1)
{
	return position == 0 && depth > 1
}

// Read the row and the retirement state in one turn. A durable job
// without a worker blocks creation pending explicit recovery.
// 0 refuse, 1 answer, 2 archived, 3 await a job, 4 prepare, 5 recover.
pub fn keyed_action(owner bool, exists bool, archived bool, pending bool, busy bool) int
	ensures
		result >= 0 && result <= 5
		(result == 0) == (!owner || (!exists && archived) || (exists && pending))
		(result == 1) == (owner && exists && !archived && !pending)
		(result == 2) == (owner && exists && archived && !pending)
		(result == 3) == (owner && !exists && !archived && busy)
		(result == 4) == (owner && !exists && !archived && !pending && !busy)
		(result == 5) == (owner && !exists && !archived && pending && !busy)
{
	if !owner || (!exists && archived) || (exists && pending) { return 0 }
	if exists { return if archived { 2 } else { 1 } }
	if busy { return 3 }
	if pending { return 5 }
	return 4
}

// Reacquire every condition after the plugin hook, including the
// restore generation in case a restore began and finished mid-hook.
pub fn keyed_commit(owns bool, live bool, registration bool, epoch bool, parent bool, vacant bool,
	journal bool, cancelled bool) bool
	ensures
		result == (owns && live && registration && epoch && parent && vacant && journal && !cancelled)
		!result || (owns && vacant && parent && journal)
		!registration || !epoch || !cancelled || !result
{
	return owns && live && registration && epoch && parent && vacant && journal && !cancelled
}

// A deletion record is written with the removal. Defer its callback
// until any old notification and journal writer have let go.
pub fn keyed_cleanup(removed bool, pending bool, registered bool, restoring bool, preparing bool, notifying bool) bool
	ensures
		result == (removed && pending && registered && !restoring && !preparing && !notifying)
		!result || (pending && !preparing && !notifying)
{
	return removed && pending && registered && !restoring && !preparing && !notifying
}

// Version 5 is reserved for server-created things. A derived id must
// never advance the monotonic version 7 allocation watermark.
pub fn keyed_identity(ordered bool, derived bool, tagged bool, server bool, requested bool) bool
	ensures
		result == ((ordered && !derived && !tagged) || (!ordered && derived && tagged && server && !requested))
		!result || !tagged || (!ordered && derived && server && !requested)
		!result || !derived || (tagged && !ordered)
{
	if tagged { return !ordered && derived && server && !requested }
	return ordered && !derived
}

// A supplied JSON null is a value. Only absence invokes preparation.
// 0 invalid, 1 no run declaration, 2 prepare, 3 take the supplied value.
pub fn creation_prepared(has_runs bool, supplied bool, trusted bool, schema_ok bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (supplied && (!trusted || !has_runs || !schema_ok))
		(result == 1) == (!has_runs && !supplied)
		(result == 2) == (has_runs && !supplied)
		(result == 3) == (has_runs && supplied && trusted && schema_ok)
{
	if !supplied { return if has_runs { 2 } else { 1 } }
	if !trusted || !has_runs || !schema_ok { return 0 }
	return 3
}

// The ordinary server path has no keeper declaration. Locks only gate
// interactive callers. Explicit denies take precedence over any allowance.
pub fn creation_run_allowed(limit int, server bool, valid bool, denied bool, restricted bool, matched bool) bool
	ensures
		result == ((limit == 0 || (server && limit == 4)) && valid && !denied && (!restricted || matched))
		!result || (valid && !denied)
		limit != 4 || !result || server
		!restricted || !result || matched
{
	return (limit == 0 || (server && limit == 4)) && valid && !denied && (!restricted || matched)
}

// The origin includes the scheme and effective port. Compare complete
// path names, never a byte prefix of the last name.
pub fn creation_url_match(origin bool, names int, prefix int, common int) bool
	ensures
		result == (origin && prefix >= 0 && names >= prefix && common == prefix)
		!result || origin
		!result || names >= prefix
{
	return origin && prefix >= 0 && names >= prefix && common == prefix
}
