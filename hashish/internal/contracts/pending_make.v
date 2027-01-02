module contracts

// A crash between recording intent and settling a preparation only
// retires an absent item. A committed item must never be retired by it.
pub fn pending_retire(live bool, journal bool, standing bool, claimed bool, registered bool, restoring bool) bool
	ensures
		result == (live && journal && !standing && !claimed && registered && !restoring)
		!result || (!standing && !restoring && !claimed)
{
	return live && journal && !standing && !claimed && registered && !restoring
}

// A crash is detected by a persisted running marker without a local
// writer. A regular hook error clears that marker and resets the streak.
pub fn pending_streak(previous int, interrupted bool) int
	ensures
		result >= 0 && result <= 5
		(result == 5) == (interrupted && previous >= 4)
		interrupted || result == 0
		!interrupted || previous < 0 || previous > 3 || result == previous + 1
{
	if !interrupted || previous < 0 { return 0 }
	if previous >= 4 { return 5 }
	return previous + 1
}

// 0 leave alone, 1 pause on a fifth crash, 2 wait for a suitable
// registration, 3 deliver. A cut or an existing owner takes precedence.
pub fn pending_dispatch(live bool, held bool, restoring bool, due bool, streak int, paused bool,
	registered bool, readable bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!live || held || restoring || !due || streak < 0 || streak > 5)
		(result == 1) == (live && !held && !restoring && due && streak == 5)
		(result == 3) == (live && !held && !restoring && due && streak >= 0 && streak < 5 && !paused && registered && readable)
		result != 2 || (paused || !registered || !readable)
{
	if !live || held || restoring || !due || streak < 0 || streak > 5 { return 0 }
	if streak == 5 { return 1 }
	if paused || !registered || !readable { return 2 }
	return 3
}

// Delay in milliseconds. Check the cap before multiplying.
pub fn pending_backoff(previous int) int
	ensures
		result >= 1000 && result <= 60000
		previous >= 1000 || result == 1000
		previous < 1000 || previous >= 30000 || result == previous * 2
		previous < 30000 || result == 60000
{
	if previous < 1000 { return 1000 }
	if previous >= 30000 { return 60000 }
	return previous * 2
}

// Only the holder of the same durable row may acknowledge a hook.
// 0 discard a stale result, 1 retry after failure, 2 acknowledge.
pub fn pending_ack(live bool, holder bool, current bool, epoch bool, aborted bool, success bool) int
	ensures
		(result == 0) == (!live || !holder || !current || !epoch || aborted)
		(result == 1) == (live && holder && current && epoch && !aborted && !success)
		(result == 2) == (live && holder && current && epoch && !aborted && success)
		result >= 0 && result <= 2
{
	if !live || !holder || !current || !epoch || aborted { return 0 }
	return if success { 2 } else { 1 }
}

// Disjoint item and workspace payloads, including after registration
// changes. A workspace callback must never read the creation input.
pub fn pending_shape(workspace bool, has_input bool, has_parent bool, target_live bool, correct_kind bool) bool
	ensures
		result == (target_live && correct_kind && has_parent == workspace && has_input != workspace)
		!result || !workspace || !has_input
{
	return target_live && correct_kind && has_parent == workspace && has_input != workspace
}

pub fn pending_record(attempts int, streak int, running bool, error_text bool) bool
	ensures
		result == (attempts >= 0 && streak >= 0 && streak < 5 && (running || streak == 0) && error_text == (attempts > 0))
		!result || running || streak == 0
{
	return attempts >= 0 && streak >= 0 && streak < 5 && (running || streak == 0) && error_text == (attempts > 0)
}

// Scope a cut by the target's current location. The origin is retained
// for a moved thing's callback and never recreates a removed parent.
pub fn pending_cut(workspace bool, target_removed bool, home_removed bool) bool
	ensures
		result == (target_removed || (!workspace && home_removed))
		!workspace || result == target_removed
{
	return target_removed || (!workspace && home_removed)
}
