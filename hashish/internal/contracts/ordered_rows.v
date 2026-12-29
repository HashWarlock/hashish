module contracts

// Merge two sorted frontiers. 0 finished, 1 retain, 2 replace,
// 3 remove, 4 insert. A common key takes priority over changed sort fields.
pub fn ordered_step(old bool, next bool, same_key bool, equal bool, earlier bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!old && !next)
		(result == 1) == (old && next && same_key && equal)
		(result == 2) == (old && next && same_key && !equal)
		(result == 3) == (old && (!next || (!same_key && earlier)))
		(result == 4) == (next && (!old || (!same_key && !earlier)))
		result == 0 || result == 4 || old
		result == 0 || result == 3 || next
{
	if !old && !next { return 0 }
	if !old { return 4 }
	if !next { return 3 }
	if same_key {
		if equal { return 1 }
		return 2
	}
	if earlier { return 3 }
	return 4
}

// No cursor can advance past its row count. mode 1 and 2 consume
// both sides. A deletion moves only the old side, an insert only the new.
pub fn ordered_cursor(at int, end int, step int, old bool) int
	ensures
		(result != at) == (at >= 0 && at < end && step >= 1 && step <= 4
			&& ((old && step != 4) || (!old && step != 3)))
		result >= at
		at > end || result <= end
		result == at || result - 1 == at
{
	if at < 0 || at >= end || step < 1 || step > 4 { return at }
	if (old && step == 4) || (!old && step == 3) { return at }
	return at + 1
}

// A fresh or recovering subscriber needs a complete value, even if the
// last good rows compare equal. 0 quiet, 1 failure, 2 root, 3 splices.
pub fn ordered_frame(failed bool, fresh bool, recovery bool, changed bool, bounded bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == failed
		(result == 2) == (!failed && (fresh || recovery || (changed && !bounded)))
		(result == 3) == (!failed && !fresh && !recovery && changed && bounded)
		(result == 0) == (!failed && !fresh && !recovery && !changed)
		result != 3 || bounded
{
	if failed { return 1 }
	if fresh || recovery { return 2 }
	if !changed { return 0 }
	if !bounded { return 2 }
	return 3
}
