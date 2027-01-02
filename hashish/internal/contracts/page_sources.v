module contracts

// Only the authenticated person holding the same live grant can keep
// reading an ordered page. A later grant never revives a released hold.
pub fn page_source_granted(person bool, open bool, issued i64, current i64) bool
	ensures
		result == (person && open && issued > 0 && current == issued)
		!result || (current > 0 && open)
		(current == issued && person) || !result
{
	return person && open && issued > 0 && current == issued
}

// A zero-sized page requests the whole list. A positive request advances
// from the current position, including after a deletion before that end.
pub fn page_source_count(visible int, total int, first int) int
	requires
		total >= 0 && total <= 65536
		visible >= 0 && visible <= total
		first >= 0 && first <= 65536
	ensures
		result >= visible && result <= total
		first > 0 || result == total
		first == 0 || result - visible <= first
		result == total || result - visible == first
		visible == total || result > visible
{
	if first == 0 || first >= total - visible { return total }
	return visible + first
}
