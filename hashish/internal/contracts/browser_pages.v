module contracts

// Handles start at one. A retired handle cannot become valid again in
// the same run, even if a start failed before its first acknowledgement.
pub fn browser_page_number(ended bool, issued int, live int) int
	ensures
		result >= 0 && result <= 4096
		(result > 0) == (!ended && issued >= 0 && issued < 4096 && live >= 0 && live <= issued && live < 32)
		result == 0 || (result == issued + 1 && result > issued && live + 1 <= 32)
{
	if ended || issued < 0 || issued >= 4096 || live < 0 || live > issued || live >= 32 {
		return 0
	}
	return issued + 1
}

pub fn browser_page_live(ended bool, issued int, handle int, present bool) bool
	ensures
		result == (!ended && present && issued >= 1 && issued <= 4096 && handle >= 1 && handle <= issued)
		!present || !ended || !result
		!result || (handle > 0 && handle <= 4096)
{
	return !ended && present && issued >= 1 && issued <= 4096 && handle >= 1 && handle <= issued
}
