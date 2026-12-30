module contracts

// Zero represents a missing bound, never an entry ID. An omitted search
// limit uses the live setting. An invalid explicit limit must not fall back.
pub fn history_search_limit(saved int, supplied bool, requested int) int
	ensures
		result >= 0 && result <= 20
		result == 0 || (saved >= 1 && saved <= 20)
		result == 0 || (supplied && result == requested) || (!supplied && result == saved)
		result != 0 || saved < 1 || saved > 20 || (supplied && (requested < 1 || requested > 20))
{
	if saved < 1 || saved > 20 { return 0 }
	if !supplied { return saved }
	return if requested < 1 || requested > 20 { 0 } else { requested }
}

// Modes 1, 2 and 3 are items, range and tail. Validate the full wire
// shape separately. At most 220 distinct entries can reach the renderer.
pub fn history_read_capacity(mode int, items int, around int, limit int, count int) int
	ensures
		result >= 0 && result <= 220
		result == 0 || (mode == 1 && result == items * (around * 2 + 1)) || (mode == 2 && result == limit) || (mode == 3 && result == count)
		result == 0 || (around >= 0 && around <= 5 && limit >= 1 && limit <= 50 && count >= 1 && count <= 20 && items >= 0 && items <= 20)
		(result > 0) == (mode >= 1 && mode <= 3 && (mode != 1 || items > 0) && items >= 0 && items <= 20 && around >= 0 && around <= 5 && limit >= 1 && limit <= 50 && count >= 1 && count <= 20)
{
	if items < 0 || items > 20 || around < 0 || around > 5 || limit < 1 || limit > 50 || count < 1 || count > 20 {
		return 0
	}
	if mode == 1 { return items * (2 * around + 1) }
	if mode == 2 { return limit }
	if mode == 3 { return count }
	return 0
}

// Negative means the interval is empty. Zero means unbounded.
// A head of one must never become an unbounded scan.
pub fn history_exclusive_end(before i64, inherited i64) i64
	ensures
		result >= -1 && result < 9007199254740991
		result <= 0 || (result + 1 == before && result > inherited)
		result != 0 || before == 0
		result != -1 || before < 0 || before > 9007199254740991 || inherited < 0 || inherited >= 9007199254740991 || (before > 0 && before <= inherited + 1)
{
	if before < 0 || before > 9007199254740991 || inherited < 0 || inherited >= 9007199254740991 {
		return -1
	}
	if before == 0 { return 0 }
	return if before <= inherited + 1 { i64(-1) } else { before - 1 }
}

pub fn history_next_entry(range_mode bool, omitted i64, lookahead i64) i64
	ensures
		result == 0 || (range_mode && result > 0 && result <= 9007199254740991)
		!range_mode || omitted <= 0 || omitted > 9007199254740991 || result == omitted
		!range_mode || omitted != 0 || lookahead < 0 || lookahead > 9007199254740991 || result == lookahead
{
	if !range_mode || omitted < 0 || omitted > 9007199254740991 { return 0 }
	if omitted > 0 { return omitted }
	return if lookahead >= 0 && lookahead <= 9007199254740991 { lookahead } else { i64(0) }
}

// The index can only propose a match. Confirm the original against the
// fixed session and conversation before returning the snippet.
pub fn history_search_hit(scoped bool, target i64, source i64, id i64, before i64, inherited i64) bool
	ensures
		!result || (scoped && target == source && source > 0 && target <= 9007199254740991)
		!result || (id > inherited && inherited >= 0 && id <= 9007199254740991)
		!result || before == 0 || (id < before && before <= 9007199254740991)
		result == (scoped && target == source && source > 0 && target <= 9007199254740991 && inherited >= 0 && id > inherited && id <= 9007199254740991 && (before == 0 || (id < before && before <= 9007199254740991)))
{
	return scoped && target == source && source > 0 && target <= 9007199254740991
		&& inherited >= 0 && id > inherited && id <= 9007199254740991
		&& (before == 0 || (id < before && before <= 9007199254740991))
}

pub fn history_guidance(code_mode bool, search bool, read bool) bool
	ensures
		result == (code_mode && search && read)
{
	return code_mode && search && read
}

// The host admits a direct model call only for an explicit request.
pub fn history_handoff(allowed bool, requested bool, direct bool, nonblank bool, units int) bool
	ensures
		result == (allowed && requested && direct && nonblank && units >= 1 && units <= 100000)
		!result || (requested && direct)
{
	return allowed && requested && direct && nonblank && units > 0 && units <= 100000
}

// Controls on a held page can change only the property they submitted.
// Ignore a late completion after a newer source, close or loss of Edit.
// 0 discard, 1 pending, 2 refused (keep saved), 3 accept.
pub fn history_pick(edit bool, open bool, current bool, value int, waiting bool, accepted bool) int
	ensures
		result >= 0 && result <= 3
		result == 0 || (edit && open && current && value >= 1 && value <= 20)
		(result == 3) == (edit && open && current && value >= 1 && value <= 20 && !waiting && accepted)
		result != 1 || waiting
		result != 2 || (!waiting && !accepted)
{
	if !edit || !open || !current || value < 1 || value > 20 { return 0 }
	if waiting { return 1 }
	return if accepted { 3 } else { 2 }
}
