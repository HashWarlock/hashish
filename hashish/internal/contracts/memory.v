module contracts

// One past the largest safe ID is the exhausted sentinel. Negative or
// smaller imported IDs can never lower the watermark.
pub fn memory_next_id(current i64, claimed i64) i64
	requires
		current >= 2 && current <= 9007199254740992
		claimed >= -9007199254740991 && claimed <= 9007199254740991
	ensures
		result >= current && result > claimed
		result <= 9007199254740992
		result == current || result == claimed + 1
{
	if claimed < current { return current }
	return claimed + 1
}

pub fn memory_can_mint(closed bool, next i64) bool
	ensures
		result == (!closed && next >= 2 && next <= 9007199254740991)
{
	if closed || next < 2 { return false }
	return next <= 9007199254740991
}

pub fn memory_can_prepare(closed bool, last i64, candidate i64) bool
	ensures
		result == (!closed && last >= 0 && candidate > last && candidate <= 9007199254740991)
{
	if closed || last < 0 || candidate <= last { return false }
	return candidate <= 9007199254740991
}

// Only the exact revision used for validation may install a staged write.
pub fn memory_can_apply(closed bool, actual i64, base i64, candidate i64) bool
	ensures
		result == (!closed && actual == base && base >= 0 && candidate > base
			&& candidate <= 9007199254740991)
{
	if closed || actual != base || base < 0 { return false }
	return candidate > base && candidate <= 9007199254740991
}

// Minting an ID or a later commit cannot invalidate an existing receipt.
// Zero is the unpublished sentinel. Closing a store revokes every handle.
pub fn memory_can_replay(closed bool, actual i64, receipt i64) bool
	ensures
		result == (!closed && receipt > 0 && receipt <= actual && actual <= 9007199254740991)
		!result || (receipt <= 9007199254740991 && actual > 0)
{
	if closed || receipt <= 0 || actual < receipt { return false }
	return actual <= 9007199254740991
}

// Publishing is an explicit decision. A staged but unapplied edit is
// neither a committed change nor an instruction to discard the edit.
pub fn memory_can_publish(staged bool, closed bool, pending bool, actual i64, expected i64) bool
	ensures
		result == (staged && !closed && !pending && actual == expected
			&& actual >= 0 && actual <= 9007199254740991)
{
	if !staged || closed || pending || actual != expected { return false }
	return actual >= 0 && actual <= 9007199254740991
}
