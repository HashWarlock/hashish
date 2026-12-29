module contracts

// A failed case or cleanup cannot be hidden by a skip. Only the
// per-model revision case can be inapplicable for an unbound provider.
pub fn kit_result(passed bool, skipped bool, optional bool, clean bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (clean && passed && !skipped)
		(result == 2) == (clean && !passed && skipped && optional)
		clean || result == 0
{
	if !clean || passed == skipped { return 0 }
	if passed { return 1 }
	if optional { return 2 }
	return 0
}

// Absolute POSIX and Windows paths follow the connected machine's
// rules even when the test runner uses a different OS.
pub fn kit_path(windows bool, posix_root bool, drive bool, share bool) bool
	ensures
		result == ((!windows && posix_root) || (windows && !posix_root && (drive || share)))
		!result || windows != posix_root
{
	if posix_root { return !windows }
	return windows && (drive || share)
}

pub fn kit_command(windows bool, exit_code int, output bool) bool
	ensures
		result == (output && ((windows && exit_code == 0) || (!windows && exit_code == 3)))
		!result || output
{
	if !output { return false }
	if windows { return exit_code == 0 }
	return exit_code == 3
}

pub fn kit_key(length int, matched bool) bool
	ensures
		result == (length == 32 && matched)
		!result || (length > 0 && matched)
{
	return length == 32 && matched
}

pub fn kit_absent(rejected bool, typed bool, missing bool) bool
	ensures
		result == (rejected && typed && missing)
		rejected || !result
		typed || !result
{
	if !rejected { return false }
	return typed && missing
}

// Index -1 denotes an unknown level. A model can omit levels but
// never duplicate them or change their order.
pub fn kit_level(previous int, next int) bool
	ensures
		result == (previous >= -1 && previous < next && next <= 6)
		!result || (next >= 0 && next <= 6)
{
	if previous < -1 || next <= previous { return false }
	return next <= 6
}

pub fn kit_auth(worker bool, reader bool, key bool, headers bool, base bool, env bool) bool
	ensures
		result == (worker && !reader && (key || headers || base || env))
		!result || (worker && !reader)
{
	if !worker || reader { return false }
	return key || headers || base || env
}

pub fn kit_manage(owner bool, reader bool, worker bool, outsider bool) bool
	ensures
		result == (owner && !reader && !worker && !outsider)
		!result || (owner && !worker)
		!outsider || !result
{
	if reader || worker { return false }
	return owner && !outsider
}

// 0 no catalog, 1 awaiting a first refresh, 2 refreshed.
pub fn kit_refresh(initial int, succeeded bool, observed int) bool
	ensures
		result == ((initial == 0 && !succeeded && observed == 0)
			|| (initial >= 1 && initial <= 2 && succeeded && observed == 2))
		!result || (succeeded == (initial > 0))
{
	if initial == 0 { return !succeeded && observed == 0 }
	if initial < 1 || initial > 2 { return false }
	return succeeded && observed == 2
}

pub fn kit_cache(original bool, retention bool, warm bool, visible bool) bool
	ensures
		result == (original && retention && warm && visible)
		!result || (retention && visible)
{
	if !original || !retention { return false }
	return warm && visible
}

pub fn kit_bound(missing bool, stale bool, current bool) bool
	ensures
		result == (missing && stale && current)
		!result || (stale && current)
{
	return missing && stale && current
}
