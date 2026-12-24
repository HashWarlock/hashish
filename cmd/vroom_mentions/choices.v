module main

// The current candidate goes before a lower score or, on a tie, a
// lexically later path. Equal score and path identify a duplicate.
fn placement(points int, saved int, lexical int) int
// verify 	ensures
// verify 		result >= -1 && result <= 1
// verify 		(result == -1) == (points > saved || (points == saved && lexical < 0))
// verify 		(result == 0) == (points == saved && lexical == 0)
// verify 		(result == 1) == (points < saved || (points == saved && lexical > 0))
{
	if points > saved || (points == saved && lexical < 0) { return -1 }
	if points == saved && lexical == 0 { return 0 }
	return 1
}

// Navigation is zero-based. Invalid input never selects a path.
pub fn move(current int, count int, delta int) int
// verify 	ensures
// verify 		result == -1 || (result >= 0 && result < count && result < 20)
// verify 		(result == -1) == (count < 1 || count > 20 || current < 0 || current >= count
// verify 			|| (delta != -1 && delta != 1))
// verify 		result == -1 || delta != -1 || current != 0 || result == count - 1
// verify 		result == -1 || delta != 1 || current != count - 1 || result == 0
// verify 		result == -1 || delta != -1 || current == 0 || result == current - 1
// verify 		result == -1 || delta != 1 || current == count - 1 || result == current + 1
{
	if count < 1 || count > 20 || current < 0 || current >= count || (delta != -1 && delta != 1) {
		return -1
	}
	if delta == -1 && current == 0 { return count - 1 }
	if delta == 1 && current == count - 1 { return 0 }
	return current + delta
}
