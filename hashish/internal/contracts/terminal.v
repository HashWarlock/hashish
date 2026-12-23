module contracts

// Walk backwards from a transcript's newest ordinal, without overlapping
// pages or overflowing when total is the last representable entry.
pub fn terminal_page(total int, last int, newer bool) int
	requires
		0 <= total && total <= 2147483647
		0 <= last && last <= total
	ensures
		0 <= result && result <= total
		!newer || result >= last
		newer || result <= last
		!newer || result - last <= 20
		newer || last - result <= 20
		!newer || result == total || result - last == 20
		newer || last <= 20 || last - result == 20
		newer || last > 20 || result == last
{
	if newer {
		if total - last <= 20 { return total }
		return last + 20
	}
	if last <= 20 { return last }
	return last - 20
}

// Reading history or expanding a message keeps the same snapshot even
// if another user appends messages or resets the room.
pub fn terminal_follow(detail bool, latest_page bool, at_end bool) bool
	ensures
		result == (!detail && latest_page && at_end)
{
	if detail || !latest_page { return false }
	return at_end
}
