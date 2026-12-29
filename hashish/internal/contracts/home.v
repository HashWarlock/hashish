module contracts

pub fn home_item(admitted bool, hidden bool, provider bool, account bool, sibling bool, managed bool) bool
	ensures
		result == (admitted && !hidden && !provider && !account && !sibling && !managed)
		admitted || !result
		!hidden || !result
{
	return admitted && !hidden && !provider && !account && !sibling && !managed
}

// A reserved provider slot must never be overwritten by session defaults.
pub fn home_defaults(count int, columns int) int
	ensures
		result >= -1 && result < 14
		(result >= 0) == (count >= 2 && (columns == 6 || columns == 7))
		result < 0 || result < count
		result < 0 || count > columns || result == count - 2
		result < 0 || count <= columns || result >= columns
{
	if count < 2 || (columns != 6 && columns != 7) { return -1 }
	if count <= columns { return count - 2 }
	if count <= 2 * columns { return count - 1 }
	return 2 * columns - 1
}

// 0 reading, 1 missing, 2 present. A pending gate prevents a redirect
// until it resolves. Only a fully satisfied gate permits Next.
pub fn tour_gate(first int, second int) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (first < 1 || second < 1 || first > 2 || second > 2)
		(result == 2) == (first == 2 && second == 2)
		result != 1 || first == 1 || second == 1
{
	if first < 1 || second < 1 || first > 2 || second > 2 { return 0 }
	if first == 1 || second == 1 { return 1 }
	return 2
}

pub fn tour_admit(owner bool, approved bool, same bool, recognized bool) bool
	ensures
		result == (owner && approved && same && recognized)
		owner || !result
		same || !result
{
	return owner && approved && same && recognized
}

// 0 refuse, 1 reuse, 2 create. Failure to determine liveness must
// never start a second workspace.
pub fn tour_open(admitted bool, saved bool, known bool, live bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!admitted || (saved && !known))
		(result == 1) == (admitted && saved && known && live)
		(result == 2) == (admitted && (!saved || (known && !live)))
{
	if !admitted || (saved && !known) { return 0 }
	if saved && live { return 1 }
	return 2
}
