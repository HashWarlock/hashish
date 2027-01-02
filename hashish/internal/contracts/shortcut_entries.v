module contracts

// The preference wire permits 50 additions and 50 removals per command.
// The native plain-text override API retains its existing smaller limit.
pub fn shortcut_lists(add int, remove int, stored bool) bool
	ensures
		result == (add >= 0 && remove >= 0 && add <= 50 && remove <= 50
			&& (stored || (add <= 32 && remove <= 32)))
		!result || (add <= 50 && remove <= 50)
{
	if add < 0 || remove < 0 { return false }
	limit := if stored { 50 } else { 32 }
	return add <= limit && remove <= limit
}

// A plain add may undo a removal. An argument-bearing add always
// replaces its own binding without reviving the hidden key beneath it.
// 0 unchanged, 1 restore, 2 append, 3 replace.
pub fn shortcut_add(own bool, removed bool, args bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!args && !removed && own)
		(result == 1) == (!args && removed)
		(result == 2) == (!own && (args || !removed))
		(result == 3) == (args && own)
{
	if !args && removed { return 1 }
	if !own { return 2 }
	if args { return 3 }
	return 0
}

// 0 unavailable, 1 fresh, 2 last good for this source. A failed open
// never counts as a parse failure and a deleted source is forgotten.
pub fn shortcut_source(readable bool, valid bool, remembered bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!readable || (!valid && !remembered))
		(result == 1) == (readable && valid)
		(result == 2) == (readable && !valid && remembered)
{
	if !readable { return 0 }
	if valid { return 1 }
	if remembered { return 2 }
	return 0
}

// 0 absent, 1 apply the whole observed layer, 2 unreadable with
// nothing to apply, 3 hold the entire previously published layer.
pub fn shortcut_layer(present bool, incomplete bool, published bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !present
		(result == 1) == (present && !incomplete)
		(result == 2) == (present && incomplete && !published)
		(result == 3) == (present && incomplete && published)
{
	if !present { return 0 }
	if !incomplete { return 1 }
	if published { return 3 }
	return 2
}

// Only a current signed-in person sees shared defaults. Configuration
// diagnostics additionally require a current owner on both checks.
pub fn shortcut_access(granted bool, person bool, diagnostics bool, owner bool) bool
	ensures
		result == (granted && person && (!diagnostics || owner))
		!result || (person && granted)
		!diagnostics || !result || owner
{
	if !granted || !person { return false }
	return !diagnostics || owner
}

// Reject invalid input, report a stale editor or a key collision, or
// permit the compare-and-swap against the caller's exact revision.
pub fn shortcut_assignment(expected i64, actual i64, valid bool, occupied bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!valid || expected < 0 || actual < 0)
		(result == 1) == (valid && expected >= 0 && actual >= 0 && (expected != actual || occupied))
		(result == 2) == (valid && expected >= 0 && expected == actual && !occupied)
{
	if !valid || expected < 0 || actual < 0 { return 0 }
	if expected != actual || occupied { return 1 }
	return 2
}
