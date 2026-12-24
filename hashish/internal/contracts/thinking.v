module contracts

// Ranks 1..7 correspond to off through max. The lowest bit offers off.
// Select the first supported rank at or above the request. If all ranks
// are lower, use the highest offered one. Zero denies an invalid input.
pub fn thinking_rank(asked int, mask int) int
	ensures
		result >= 0 && result <= 7
		(result == 0) == (asked < 1 || asked > 7 || mask < 1 || mask > 127)
		result == 0 || (mask & (int(1) << (result - 1))) != 0
		result == 0 || result >= asked || mask < (int(1) << result)
		result == 0 || result <= asked || (mask & ((int(1) << (result - 1)) - (int(1) << (asked - 1)))) == 0
{
	if asked < 1 || asked > 7 || mask < 1 || mask > 127 { return 0 }
	// Ignore lower offers. When a higher offer exists, isolate its
	// lowest set bit. Otherwise keep the full mask and take its top bit.
	eligible := mask & -(int(1) << (asked - 1))
	choice := if eligible == 0 { mask } else { eligible & -eligible }
	if choice >= 64 { return 7 }
	if choice >= 32 { return 6 }
	if choice >= 16 { return 5 }
	if choice >= 8 { return 4 }
	if choice >= 4 { return 3 }
	return 1 + (choice >> 1)
}
