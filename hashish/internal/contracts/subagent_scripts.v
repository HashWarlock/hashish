module contracts

// Only fixed, independently checkable calls may enter a child round.
// Catch, image display and timed execution require other host capabilities.
pub fn sub_script_allowed(nested bool, count int, caught bool, timed bool, display bool) bool
	ensures
		result == (!caught && !timed && !display && count >= 1 && count <= 16 && (nested || count == 1))
		!result || (count >= 1 && count <= 16)
		!result || (nested || count == 1)
{
	return !caught && !timed && !display && count > 0 && count <= 16 && (nested || count == 1)
}

// Preserve the operation key of existing one-call journals. Distinct
// positive slots in a larger program produce different request suffixes.
pub fn sub_script_slot(count int, index int) int
	ensures
		result >= -1 && result <= 16
		(result == -1) == (count < 1 || count > 16 || index < 0 || index >= count)
		(result == 0) == (count == 1 && index == 0)
		result <= 0 || (index >= 0 && index < count && count <= 16 && result == index + 1)
{
	if count < 1 || count > 16 || index < 0 || index >= count { return -1 }
	if count == 1 { return 0 }
	return index + 1
}
