module contracts

// Lists of plain strings may be passed by local callers only. No list
// shape, including an empty list, is valid on the message wire.
pub fn catalog_list(local bool, size int, strings_only bool, bytes int) bool
	ensures
		result == (local && size >= 0 && size <= 128 && strings_only && bytes >= 0 && bytes <= 4096)
		local || !result
{
	return local && size >= 0 && size <= 128 && strings_only && bytes >= 0 && bytes <= 4096
}

// File-tree labels promote before rounding 999.5K. An invalid count
// has no scale and must never reach division.
pub fn catalog_tree_unit(count i64) int
	ensures
		(result == 0) == (count < 0 || count > 9007199254740991)
		(result == 1) == (count >= 0 && count < 1000)
		(result == 1000) == (count >= 1000 && count < 999500)
		(result == 1000000) == (count >= 999500 && count <= 9007199254740991)
		result == 0 || result == 1 || result == 1000 || result == 1000000
{
	if count < 0 || count > 9007199254740991 { return 0 }
	if count < 1000 { return 1 }
	if count < 999500 { return 1000 }
	return 1000000
}

// For a nonnegative finite price the comparisons are supplied in ascending
// order. A positive sub-cent amount must not appear as a zero-dollar charge.
// 0 = below a cent, 1 = cents, 2 = dollars, 3 = compact dollars.
pub fn catalog_price(positive bool, cent bool, rounds_hundred bool, thousand bool) int
	ensures
		(result == -1) == ((!positive && cent) || (!cent && rounds_hundred) || (!rounds_hundred && thousand))
		(result == 0) == (positive && !cent && !rounds_hundred && !thousand)
		(result == 1) == ((!positive || cent) && (positive || !cent) && !rounds_hundred && !thousand)
		(result == 2) == (positive && cent && rounds_hundred && !thousand)
		(result == 3) == (positive && cent && rounds_hundred && thousand)
		result >= -1 && result <= 3
{
	if (!positive && cent) || (!cent && rounds_hundred) || (!rounds_hundred && thousand) { return -1 }
	if thousand { return 3 }
	if rounds_hundred { return 2 }
	if positive && !cent { return 0 }
	return 1
}

// Round one magnitude, already expressed in units of its final digit.
pub fn catalog_round(prefix i64, digit int) i64
	ensures
		(result == -1) == (prefix < 0 || prefix > 9007199254740991 || digit < 0 || digit > 9 || (digit >= 5 && prefix == 9007199254740991))
		result == -1 || (result >= 0 && result <= 9007199254740991)
		result == -1 || digit >= 5 || result == prefix
		result == -1 || digit < 5 || result == prefix + 1
{
	if prefix < 0 || prefix > 9007199254740991 || digit < 0 || digit > 9 { return -1 }
	if digit < 5 { return prefix }
	if prefix == 9007199254740991 { return -1 }
	return prefix + 1
}
