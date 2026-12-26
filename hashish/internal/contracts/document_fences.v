module contracts

// A handle may still read a pinned value after its attempt is sealed.
// Every cold load and every mutation must pass a second live check.
pub fn document_access(ended bool, sealed bool, released bool, owned bool, cached_read bool) bool
	ensures
		result == (!ended && !released && owned && (cached_read || !sealed))
		!result || (!ended && owned)
		!sealed || !result || cached_read
{
	if ended || released || !owned { return false }
	return cached_read || !sealed
}

// Phase 1 holds drafts, 2 awaits the store, 3 passed its admission
// fence and 0 is terminal. Never release a successor's turn.
pub fn document_cut(phase int, same bool) bool
	ensures
		result == (same && (phase == 1 || phase == 2))
		phase != 3 || !result
{
	return same && (phase == 1 || phase == 2)
}

pub fn document_admit(phase int, same bool, sealed bool) bool
	ensures
		result == (same && !sealed && phase == 2)
		!result || !sealed
{
	return same && phase == 2 && !sealed
}

// A seal after admission cannot cancel adoption. Only the admitted
// holder can publish, and only the entire prepared batch can appear.
pub fn document_visible(phase int, same bool, committed bool, count int) int
	ensures
		result == 0 || result == count
		(result > 0) == (phase == 3 && same && committed && count >= 1 && count <= 256)
		result >= 0 && result <= 256
{
	if !committed || !same || phase != 3 || count < 1 || count > 256 { return 0 }
	return count
}

pub fn document_expired(pins int, persisted bool, keyed bool, since i64, now i64) bool
	ensures
		result == (pins == 0 && persisted && keyed && since >= 0
			&& now >= 600000 && since <= now - 600000)
		!result || (since <= now && pins == 0)
{
	if pins != 0 || !persisted || !keyed || since < 0 || now < 600000 { return false }
	return since <= now - 600000
}

// Reopening without a migration is legal only for the same contract.
pub fn document_compatible(stored int, version int, same_shape bool, same_kind bool) bool
	ensures
		result == (version >= 1 && stored == version && same_shape && same_kind)
		!result || (stored > 0 && stored == version)
{
	return version > 0 && stored == version && same_shape && same_kind
}
