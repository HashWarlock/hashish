module contracts

// A fresh lease after summary placement must replay a committed pair.
// The provider can propose a new call only beyond the complete prefix
// and only from the unspent part of the original budget.
fn recovered_read(limit int, prior int, done bool, saved int, index int,
	approved bool, placed bool, live bool, duplicate bool) int
	ensures
		result == 0 || result == 1 || result == 3
		!duplicate || result != 3
		result != 3 || (index == saved && saved >= 1 && saved < limit && limit <= 4)
		result != 1 || (approved && placed && live && index >= 0 && index < saved)
		!done || !approved || !placed || !live || prior < 0 || prior >= limit || limit > 4
			|| saved != prior + 1 || index < 0 || index >= saved || result == 1
{
	if !overflow_resume(approved, placed) || !live
		|| !retained_prefix(limit, prior, true, done, saved, true) { return 0 }
	if index == saved && !duplicate && read_slot(limit, saved, false) { return 3 }
	return retained_action(live, done, prior + 1, saved, index)
}
