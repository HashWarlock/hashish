module contracts

// Bound the caller's UTF-8 input before splitting or decoding a prefix.
// A fully escaped key includes the lifecycle stage (up to 16384 bytes),
// two classification slugs, product and case identifiers, and separators.
pub fn knowledge_filter_size(name string, size int) bool
	ensures
		result == (size > 0 && ((name == 'prefix' && size <= 50176)
			|| ((name == 'stage' || name == 'owner' || name == 'outcome') && size <= 16384)
			|| (name == 'product' && size <= 128)
			|| ((name == 'topic' || name == 'intent') && size <= 64)
			|| (name == 'status' && size <= 7)
			|| (name == 'query' && size <= 256)))
{
	if size <= 0 { return false }
	if name == 'prefix' { return size <= 50176 }
	if name == 'stage' || name == 'owner' || name == 'outcome' { return size <= 16384 }
	if name == 'product' { return size <= 128 }
	if name == 'topic' || name == 'intent' { return size <= 64 }
	if name == 'status' { return size <= 7 }
	return name == 'query' && size <= 256
}

// Every candidate must be inside the authorized prefix interval and
// present in all requested facet sets, including when no facet is set.
pub fn knowledge_candidate(total int, lo int, hi int, row int, required int, hits int) bool
	ensures
		result == (0 <= lo && lo <= row && row < hi && hi <= total
			&& required >= 0 && required <= 7 && hits == required)
		!result || (row >= 0 && row < total)
{
	if lo < 0 || hi > total || row < lo || row >= hi {
		return false
	}
	return required >= 0 && required <= 7 && hits == required
}

// An exact count is retained even when the sorted response is truncated.
pub fn knowledge_page(matches int) (take int, truncated bool)
	requires
		matches >= 0
	ensures
		take >= 0 && take <= 500 && take <= matches
		truncated == (matches > 500)
		truncated == (take < matches)
		!truncated || take == 500
{
	if matches > 500 { return 500, true }
	return matches, false
}
