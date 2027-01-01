module contracts

// Request credentials are resolved by the host. A reusable address is
// still tied to one particular sign-in, person, route and generation.
pub fn file_session(person bool, same_principal bool, member bool, before i64, current i64,
	expires i64, now i64) bool
	ensures
		result == (person && same_principal && member && before > 0 && current == before && now >= 0 && expires > now)
		!result || (current > 0 && member && expires > 0)
{
	return person && same_principal && member && before > 0 && current == before && now >= 0 && expires > now
}

pub fn file_ticket(exact bool, active bool, stored bool, issued i64, expires i64, now i64) bool
	ensures
		result == (exact && active && stored && issued >= 0 && issued <= now && now < expires)
		!result || (stored && active && expires > issued)
{
	return exact && active && stored && issued >= 0 && issued <= now && now < expires
}

pub fn file_chunk(remaining i64) int
	ensures
		result >= 0 && result <= 262144
		(result == 0) == (remaining <= 0)
		remaining <= 0 || result <= remaining
		remaining < 262144 || result == 262144
		remaining <= 0 || remaining > 262144 || result == remaining
{
	if remaining < 1 { return 0 }
	if remaining > 262144 { return 262144 }
	return int(remaining)
}

pub fn file_send(open bool, before bool, after bool, same_file bool, requested int, actual int) bool
	ensures
		result == (open && before && after && same_file && requested > 0 && requested <= 262144 && actual == requested)
		!result || (after && actual > 0 && actual <= 262144)
{
	return open && before && after && same_file && requested > 0 && requested <= 262144 && actual == requested
}

// Map a syntactically valid byte interval to its HTTP outcome before
// subtracting or adding bounds. An inverted interval is ignored by Chord.
pub fn file_range(size i64, valid bool, suffix bool, first i64, last i64) int
	ensures
		result == 200 || result == 206 || result == 416
		valid || result == 200
		!valid || size > 0 || result == 416
		result != 206 || (valid && size > 0 && ((suffix && last > 0) || (!suffix && first >= 0 && first < size && last >= first)))
		!(valid && !suffix && first >= size) || result == 416
		!(valid && suffix && last == 0) || result == 416
{
	if !valid { return 200 }
	if size <= 0 || (suffix && last <= 0) || (!suffix && (first < 0 || first >= size)) {
		return 416
	}
	if !suffix && last < first { return 200 }
	return 206
}

pub fn file_page(total int, shown int, more bool, authorized bool) int
	ensures
		result >= 0 && result <= 16384
		authorized || result == 0
		total < 0 || result <= total
		more || result <= 200
		result == 0 || result - shown <= 200
		!authorized || shown < 0 || shown > total || total > 16384 || !more || result >= shown
		result == 0 || (authorized && shown >= 0 && shown <= total && total <= 16384)
{
	if !authorized || shown < 0 || total < shown || total > 16384 { return 0 }
	base := if more { shown } else { 0 }
	return if total - base > 200 { base + 200 } else { total }
}

// A reader can only create a new attachment using a claimed slot. Ordinary
// uploads require Use both when the address is issued and at publication.
pub fn file_write(active bool, slot bool, exact bool, attachment bool, before bool, now bool,
	size i64) bool
	ensures
		result == (active && size >= 0 && size <= (i64(2147483647) + 1) && ((attachment && slot && exact) || (!attachment && before && now)))
		!result || (active && size >= 0 && size <= (i64(2147483647) + 1))
		!result || attachment || (before && now)
		!result || !attachment || (slot && exact)
{
	if !active || size < 0 || size > (i64(2147483647) + 1) { return false }
	return if attachment { slot && exact } else { before && now }
}
