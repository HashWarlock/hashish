module contracts

pub fn fixture_exit_start(open bool, active bool) bool
	ensures
		result == (open && !active)
		!result || open
		!active || !result
{
	return open && !active
}

// A guarded run can examine the recorded names after a fixture retires
// its loader. The public live audit still rejects every closed loader.
pub fn fixture_exit_retain(closed bool, final_check bool, guarded bool) bool
	ensures
		result == (!closed || (final_check && guarded))
		!closed || !result || (final_check && guarded)
{
	if !closed { return true }
	return final_check && guarded
}

// 0 success, 1 case failed, 2 changed files, 3 lost checkout. Never
// publish file names after a checkout identity failure.
pub fn fixture_exit_result(passed bool, intact bool, changed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (passed && intact && !changed)
		(result == 1) == (!passed && intact && !changed)
		(result == 2) == (intact && changed)
		(result == 3) == !intact
		!changed || result != 0
{
	if !intact { return 3 }
	if changed { return 2 }
	if !passed { return 1 }
	return 0
}
