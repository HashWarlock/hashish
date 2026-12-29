module contracts

// Clamp a person's Back/Forward gesture without overflowing on an extreme
// delta. Invalid or closed histories have no reachable position.
pub fn page_destination(open bool, count int, index int, delta int) int
	ensures
		(result == -1) == (!open || index < 0 || index >= count)
		result == -1 || (result >= 0 && result < count)
		result == -1 || delta > -index || result == 0
		result == -1 || delta < count - index || result == count - 1
		result == -1 || delta < -index || delta >= count - index || result - index == delta
{
	if !open || index < 0 || index >= count { return -1 }
	if delta <= -index { return 0 }
	if delta >= count - index { return count - 1 }
	return index + delta
}

// An owner traversal is deferred until the next turn. Another navigation
// can discard the target entry or cancel the pending traversal.
pub fn page_commit(open bool, pending bool, found bool) int
	ensures
		(result == 0) == (!open || !pending)
		(result == 1) == (open && pending && found)
		(result == 2) == (open && pending && !found)
		result >= 0 && result <= 2
{
	if !open || !pending { return 0 }
	return if found { 1 } else { 2 }
}
