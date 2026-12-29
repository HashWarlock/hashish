module contracts

// A structural error takes precedence over an outstanding hook. An
// archive already applied is a read-only success even after a retry.
// 0 wrong parent, 1 unchanged, 2 archive, 3 restore, 4 a live parent
// intervenes, 5 a committed make has not completed its made hook.
pub fn archive_action(choice int, restoring_below bool, making bool) int
	ensures
		result >= 0 && result <= 5
		(result == 1) == (choice == 1)
		(result == 2) == (choice == 2 && !making)
		(result == 3) == (choice == 3)
		(result == 4) == (choice == 0 && restoring_below)
		(result == 5) == (choice == 2 && making)
{
	if choice < 0 || choice > 3 { return 0 }
	if choice == 0 && restoring_below { return 4 }
	if choice == 2 && making { return 5 }
	return choice
}

// The origin and current home can differ after a move. Neither subtree
// can be archived while the committed item still needs its hook.
pub fn archive_held(pending bool, origin bool, current bool) bool
	ensures
		result == (pending && (origin || current))
{
	return pending && (origin || current)
}

// A parent supplied on a signed handle always binds the deletion to that
// exact edge. Only a trusted store operation can leave the parent unset.
pub fn workspace_cut(known bool, root bool, supplied bool, matches bool) bool
	ensures
		result == (known && !root && (!supplied || matches))
		!result || !supplied || matches
{
	return known && !root && (!supplied || matches)
}

// A runner holds one in-process claim. The pending record remains on
// disk until the callback succeeds against a current binding.
pub fn made_claim(live bool, pending bool, busy bool, cancelled bool) bool
	ensures
		result == (live && pending && !busy && !cancelled)
{
	return live && pending && !busy && !cancelled
}

// 0 discard a late answer, 1 retain for retry, 2 acknowledge success.
pub fn made_settle(active bool, current bool, cancelled bool, succeeded bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!active || !current || cancelled)
		(result == 1) == (active && current && !cancelled && !succeeded)
		(result == 2) == (active && current && !cancelled && succeeded)
{
	if !active || !current || cancelled { return 0 }
	return if succeeded { 2 } else { 1 }
}

pub fn made_failure_count(previous int) int
	ensures
		result > 0 && result <= 2147483647
		previous < 0 || previous >= 2147483647 || result == previous + 1
		previous < 2147483647 || result == 2147483647
{
	if previous < 0 { return 1 }
	if previous >= 2147483647 { return 2147483647 }
	return previous + 1
}

// A timestamp identifies one archive, even on a stopped or regressing
// clock. Zero signals exhaustion or an unrepresentable time.
pub fn archive_stamp(last i64, now i64) i64
	ensures
		result >= 0 && result <= 9007199254740991
		result == 0 || (result > last && result >= now)
		(result != 0) == (last >= 0 && last < 9007199254740991 && now >= 0 && now <= 9007199254740991)
		result == 0 || now <= last || result == now
		result == 0 || now > last || result == last + 1
{
	if last < 0 || last >= 9007199254740991 || now < 0 || now > 9007199254740991 { return 0 }
	if now > last { return now }
	return last + 1
}
