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

// Page Up and Page Down move by one screenful or 20 messages, whichever
// is smaller. A key can cross at most one boundary in a nonempty history.
pub fn terminal_jump(total int, selected int, body int, newer bool) int
	requires
		1 <= total && total <= 2147483647
		1 <= selected && selected <= total
		1 <= body && body <= 2147483647
	ensures
		1 <= result && result <= total
		!newer || result >= selected
		newer || result <= selected
		result - selected <= 20 && selected - result <= 20
		result - selected <= body && selected - result <= body
		!newer || result == total || result - selected == body || result - selected == 20
		newer || result == 1 || selected - result == body || selected - result == 20
{
	step := if body > 20 { 20 } else { body }
	if newer {
		if total - selected <= step { return total }
		return selected + step
	}
	if selected <= step { return 1 }
	return selected - step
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
