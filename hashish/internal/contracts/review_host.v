module contracts

// Authentication and product membership are host assertions. Review notes
// belong to people. Only a document in its home session can be sent.
pub fn review_access(read bool, allow bool, person bool, agent bool, notes bool,
	caret bool, send bool, home bool, now i64, until i64, epoch i64) bool
	ensures
		result == (read && allow && person != agent && now >= 0 && now < until && epoch > 0
			&& (!notes || person) && (!caret || agent) && (!send || (home && person)))
		!result || !send || (person && !agent && home)
		now < until || !result
{
	if !read || !allow || person == agent || now < 0 || now >= until || epoch <= 0 { return false }
	if (notes && !person) || (caret && !agent) { return false }
	return !send || (home && person)
}

pub fn review_release(current bool, held i64, epoch i64) bool
	ensures
		result == (current && held > 0 && held == epoch)
{
	return current && held > 0 && held == epoch
}

// Pi limits server writes in UTF-8 bytes and typing in UTF-16 units.
// A single UTF-16 unit accounts for at most three UTF-8 bytes.
pub fn review_size(typing bool, units int, bytes int) bool
	ensures
		result == (units >= 0 && units <= 2097152 && bytes >= units && bytes <= 6291456
			&& (typing || bytes <= 2097152))
{
	return units >= 0 && units <= 2097152 && bytes >= units && bytes <= 6291456
		&& (typing || bytes <= 2097152)
}

pub fn review_base(base int, floor int, head int) bool
	ensures
		result == (floor >= 1 && base >= floor && base <= head && head < 2147483647)
{
	return floor > 0 && floor <= base && base <= head && head < 2147483647
}

// Changes and selections use half-open UTF-16 coordinates. Validate before
// addition. The text adapter separately rejects split surrogate pairs.
pub fn review_change(left int, right int, added int, units int) bool
	ensures
		result == (units >= 0 && units <= 2097152 && left >= 0 && right >= left && right <= units
			&& added >= 0 && added <= 2097152 && left + added + (units - right) <= 2097152)
{
	return units >= 0 && units <= 2097152 && left >= 0 && right >= left && right <= units
		&& added >= 0 && added <= 2097152 && left + added + (units - right) <= 2097152
}

fn review_offset(base int, delta int, _limit int) int
	requires
		base >= 0 && base <= 2097152 && delta >= 0 && delta <= _limit && _limit <= 2097152
		base + _limit <= 2097152
	ensures
		result == base + delta
		result >= base && result <= 2097152 && result <= base + _limit
		delta == 0 || result > base
		delta == _limit || result < base + _limit
{
	return base + delta
}

// Rebase edits only when disjoint. A caret on an insertion follows it.
// A conflicting replacement is rejected before changing any document.
pub fn review_rebase(start int, end int, left int, right int, added int, units int) (lo int, hi int)
	ensures
		(lo == -1) == (hi == -1)
		(lo == -1) == (units < 0 || units > 2097152 || left < 0 || right < left || right > units
			|| added < 0 || added > 2097152 || left + added + (units - right) > 2097152
			|| start < 0 || end > units || end < start || (right > start && left < end))
		lo == -1 || (lo >= 0 && hi >= lo && hi <= left + added + (units - right))
		lo == -1 || right > start || hi == left + added + (end - right)
		lo == -1 || right <= start || hi == end
		lo == -1 || (right <= start || left >= end)
		lo == -1 || right > start || lo == left + added + (start - right)
		lo == -1 || right <= start || lo == start
{
	if !review_change(left,right,added,units) || start < 0 || end < start || end > units {
		return -1,-1
	}
	if right <= start {
		last := review_offset(left + added,end - right,units - right)
		first := review_offset(left + added,start - right,end - right)
		return first,last
	}
	if left >= end { return start,end }
	return -1,-1
}

// A deleted passage is a terminal state. When the rightmost original
// character is removed, later insertions at that edge stay in the quote.
pub fn review_range(start int, end int, gone bool, left int, right int, added int, units int) (lo int, hi int, lost bool)
	ensures
		(lo == -1) == (hi == -1)
		(lo == -1) == (units < 0 || units > 2097152 || left < 0 || right < left || right > units
			|| added < 0 || added > 2097152 || left + added + (units - right) > 2097152
			|| start < 0 || end > units || (end <= start && !(start == 0 && end == 0)))
		lo == -1 || (lo == 0 && hi == 0 && lost) || (lo >= 0 && hi > lo && hi <= left + added + (units - right))
		lo == -1 || ((hi == 0) == ((start == 0 && end == 0) || (left <= start && right >= end)))
		lo == -1 || hi == 0 || right > start || lo == left + added + (start - right)
		lo == -1 || hi == 0 || left <= start || lo == start
		lo == -1 || hi == 0 || right >= end || hi == left + added + (end - right)
		lo == -1 || hi == 0 || left <= end || hi == end
		lo == -1 || hi == 0 || !gone || lost
{
	if !review_change(left,right,added,units) || start < 0 || end > units { return -1,-1,false }
	if start == 0 && end == 0 { return 0,0,true }
	if end <= start { return -1,-1,false }
	if left <= start && right >= end { return 0,0,true }
	base := left + added
	if right < end {
		next := review_offset(base,end - right,units - right)
		if right <= start { return review_offset(base,start - right,end - right),next,gone }
		if left <= start { return base,next,gone }
		return start,next,gone
	}
	if left < end || (left == end && gone) { return start,base,true }
	return start,end,gone
}

// 0 refuses, 1 returns the durable receipt, 2 retries the frozen message,
// 3 projects a new message from the current text and the private notes.
pub fn review_route(grant bool, receipt bool, owned bool, pending bool, count int) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (grant && receipt)
		(result >= 2) == (grant && !receipt && owned && count > 0 && count <= 50)
		result < 2 || ((result == 2) == pending)
{
	if !grant { return 0 }
	if receipt { return 1 }
	if !owned || count < 1 || count > 50 { return 0 }
	return if pending { 2 } else { 3 }
}

// The session input limit counts the escaped element in Unicode scalars.
// The independent sender block and the stored data do not count against it.
pub fn review_input(count int, characters int, anchored bool, author bool, scoped bool) bool
	ensures
		result == (count > 0 && count <= 50 && characters > 0 && characters <= 1000000
			&& anchored && author && scoped)
		!result || (author && scoped && anchored)
{
	return count > 0 && count <= 50 && characters > 0 && characters <= 1000000
		&& anchored && author && scoped
}

// Every retired document remains a tombstone. Retrying a completed retirement
// succeeds without granting a stale handle access to any other operation.
pub fn review_lifecycle(live bool, retired bool, removing bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (live && !retired)
		(result == 2) == (removing && retired && !live)
		!retired || removing || result == 0
{
	if live && !retired { return 1 }
	if removing && retired && !live { return 2 }
	return 0
}
