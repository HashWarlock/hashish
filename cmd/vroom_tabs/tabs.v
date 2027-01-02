module main

// Pi layout commands (MIT, docs/vroom/PI-LICENSE). The browser passes
// gesture and key numbers. Tile labels, IDs and grants stay out of Wasm.
// scripts/verify.sh enables these same bodies with their postconditions.

// 1 arm prefix, 2 select region, 3..6 focus, 7..10 move, 11..12 split,
// 13 close, 14 zoom, 15..16 previous/next, 17..25 numbered tab.
pub fn tab_key(key int, armed bool, primary bool, shift bool, field bool, blocked bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 25
// verify 		!blocked || result == 0
// verify 		(result == 1) == (!blocked && primary && !shift && key == 59)
// verify 		(result == 2) == (!blocked && primary && !shift && !field && key == 97)
// verify 		result <= 2 || (armed && !primary && !blocked)
// verify 		result < 7 || result > 10 || (shift && key >= 1 && key <= 4)
// verify 		result < 11 || !shift
// verify 		result < 17 || (key >= 49 && key <= 57 && result == key - 32)
{
	if blocked { return 0 }
	if primary {
		if !shift && key == 59 { return 1 }
		if !field && !shift && key == 97 { return 2 }
		return 0
	}
	if !armed { return 0 }
	if key >= 1 && key <= 4 {
		if shift { return key + 6 }
		return key + 2
	}
	if shift { return 0 }
	if key == 92 { return 11 }
	if key == 45 { return 12 }
	if key == 119 { return 13 }
	if key == 122 { return 14 }
	if key == 91 { return 15 }
	if key == 93 { return 16 }
	if key >= 49 && key <= 57 { return key - 32 }
	return 0
}

// A missing target, lone tab, current digit or stale index does nothing.
pub fn tab_target(action int, at int, count int) int
// verify 	ensures
// verify 		result == -1 || (result >= 0 && result < count && result != at)
// verify 		result < 0 || (count >= 2 && count <= 48 && at >= 0 && at < count)
// verify 		result < 0 || (action >= 15 && action <= 25)
// verify 		result < 0 || action < 17 || result == action - 17
// verify 		result < 0 || action != 15 || result == at - 1 || (at == 0 && result == count - 1)
// verify 		result < 0 || action != 16 || result == at + 1 || (at == count - 1 && result == 0)
{
	if count < 2 || count > 48 || at < 0 || at >= count { return -1 }
	if action == 15 {
		if at == 0 { return count - 1 }
		return at - 1
	}
	if action == 16 {
		if at == count - 1 { return 0 }
		return at + 1
	}
	if action < 17 || action > 25 || action - 17 >= count || action - 17 == at {
		return -1
	}
	return action - 17
}

// Basis points inside a measured pane. Horizontal edges win equal ties.
// The central half merges the tab. A point outside the body is no drop.
pub fn tab_drop(x int, y int) int
// verify 	ensures
// verify 		result >= -1 && result <= 4
// verify 		(result == -1) == (x < 0 || y < 0 || x > 10000 || y > 10000)
// verify 		(result == 0) == (x >= 2500 && x <= 7500 && y >= 2500 && y <= 7500)
// verify 		result != 1 || (x < 2500 && x <= y && x <= 10000 - y)
// verify 		result != 2 || (x > 7500 && 10000 - x <= y && 10000 - x <= 10000 - y)
// verify 		result != 3 || (y < 2500 && y < x && y < 10000 - x)
// verify 		result != 4 || (y > 7500 && 10000 - y < x && 10000 - y < 10000 - x)
{
	if x < 0 || y < 0 || x > 10000 || y > 10000 { return -1 }
	if x < 2500 && x <= y && x <= 10000 - y { return 1 }
	if x > 7500 && 10000 - x <= y && 10000 - x <= 10000 - y { return 2 }
	if y < 2500 { return 3 }
	if y > 7500 { return 4 }
	return 0
}

// An edit response belongs to exactly one visible dashboard generation.
// 0 discard, 1 install, 2 reload authoritative state after an ambiguous write.
pub fn tab_reply(live bool, same bool, allowed bool, write bool, expected int, received int) int
// verify 	ensures
// verify 		result >= 0 && result <= 2
// verify 		result == 0 || (live && same)
// verify 		result != 1 || (allowed && received >= 0 && expected >= 0)
// verify 		result != 1 || !write || (expected < 2147483647 && received == expected + 1)
// verify 		result != 1 || write || received >= expected
// verify 		(result == 2) == (live && same && write && (expected < 0 || !allowed
// verify 			|| expected >= 2147483647 || received != expected + 1))
{
	if !live || !same { return 0 }
	if write {
		if !allowed || expected < 0 || expected >= 2147483647 || received != expected + 1 {
			return 2
		}
		return 1
	}
	if !allowed || expected < 0 || received < expected { return 0 }
	return 1
}

// Desktop dashboard aliases. A prefix can only start on a tile and
// ends at focus loss, after one second or on the first non-modifier.
// 0 leave, 1 arm, 2 cancel, 3 invoke one registered local action.
pub fn dashboard_key(tile bool, blocked bool, primary bool, modified bool, shift bool,
	key int, armed bool, elapsed int, assigned bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 3
// verify 		result == 0 || (tile && !blocked)
// verify 		(result == 1) == (tile && !blocked && primary && !modified && shift && key == 107)
// verify 		result != 2 || (armed && key == 27)
// verify 		result != 3 || (armed && assigned && !primary && !modified && !shift)
// verify 		result != 3 || (elapsed >= 0 && elapsed <= 1000)
// verify 		result != 3 || (key >= 97 && key <= 122) || (key >= 48 && key <= 57)
{
	if !tile || blocked { return 0 }
	if primary && !modified && shift && key == 107 { return 1 }
	if !armed || elapsed < 0 || elapsed > 1000 || primary || modified || shift { return 0 }
	if key == 27 { return 2 }
	if !assigned { return 0 }
	if (key >= 97 && key <= 122) || (key >= 48 && key <= 57) { return 3 }
	return 0
}
