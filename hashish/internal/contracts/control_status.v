module contracts

// Precedence for a single plugin. Refused and shadowed folders never
// inherit the state of a different, running implementation.
pub fn control_entry(verdict int, running bool, pending_off bool, off bool, pending_on bool,
	install bool, failing bool, dirty bool) int
	ensures
		result >= 0 && result <= 10
		(result == 0) == (verdict < 1 || verdict > 3)
		(result == 1) == (verdict == 1 && !running)
		(result == 2) == (verdict == 1 && running)
		(result == 3) == (verdict == 2)
		(result == 4) == (verdict == 3 && pending_off)
		(result == 5) == (verdict == 3 && !pending_off && off)
		(result == 6) == (verdict == 3 && !pending_off && !off && pending_on)
		(result == 7) == (verdict == 3 && !pending_off && !off && !pending_on && install)
		(result == 8) == (verdict == 3 && !pending_off && !off && !pending_on && !install && failing)
		(result == 9) == (verdict == 3 && !pending_off && !off && !pending_on && !install && !failing && dirty)
		(result == 10) == (verdict == 3 && !pending_off && !off && !pending_on && !install && !failing && !dirty)
{
	if verdict == 1 { return if running { 2 } else { 1 } }
	if verdict == 2 { return 3 }
	if verdict != 3 { return 0 }
	if pending_off { return 4 }
	if off { return 5 }
	if pending_on { return 6 }
	if install { return 7 }
	if failing { return 8 }
	return if dirty { 9 } else { 10 }
}

// Report only the highest priority issue, counting distinct failing
// plugins across hosts before considering restart or pending changes.
pub fn control_priority(failed int, invalid bool, restart bool, changes int, updates int) int
	ensures
		result >= 0 && result <= 5
		(result == 1) == (failed > 0)
		(result == 2) == (failed <= 0 && invalid)
		(result == 3) == (failed <= 0 && !invalid && restart)
		(result == 4) == (failed <= 0 && !invalid && !restart && changes > 0)
		(result == 5) == (failed <= 0 && !invalid && !restart && changes <= 0 && updates > 0)
		(result == 0) == (failed <= 0 && !invalid && !restart && changes <= 0 && updates <= 0)
{
	if failed > 0 { return 1 }
	if invalid { return 2 }
	if restart { return 3 }
	if changes > 0 { return 4 }
	if updates > 0 { return 5 }
	return 0
}

// First mention determines position. Merge reasons only on a plugin
// or an unresolved name. A duplicate source must never replace its key.
pub fn control_add(known bool, repository bool, repeated bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == !known
		(result == 2) == (known && !repository && !repeated)
		(result == 0) == (known && (repository || repeated))
{
	if !known { return 1 }
	if repository || repeated { return 0 }
	return 2
}
