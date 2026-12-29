module contracts

fn kit_failed_cleanup_step(passed bool, skipped bool, optional bool) int
	ensures
		result == 0
{
	return kit_result(passed, skipped, optional, false)
}

fn kit_platform_step(windows bool, posix_root bool, drive bool, share bool, code int) int
	ensures
		result == 0 || (windows != posix_root && ((windows && code == 0) || (!windows && code == 3)))
		result != 2
{
	home := kit_path(windows, posix_root, drive, share)
	echo := kit_command(windows, code, true)
	return kit_result(home && echo, false, false, true)
}

fn kit_reconnect_step(first bool, second bool, close bool) int
	ensures
		(result == 1) == (first && second && close)
		result != 2
{
	return kit_result(first && second, false, false, close)
}

fn kit_reload_key_step(first int, next int, same bool) int
	ensures
		result == 0 || (same && first == 32 && next == 32)
		result != 2
{
	ok := kit_key(first, true) && kit_key(next, same)
	return kit_result(ok, false, false, true)
}

fn kit_failed_lookup_step(typed bool, missing bool) int
	ensures
		result == 0
{
	ok := kit_absent(true, true, true) && kit_absent(false, typed, missing)
	return kit_result(ok, false, false, true)
}

fn kit_ordinal_step(first int, next int) bool
	ensures
		!result || (first >= 0 && next > first && next <= 6)
{
	return kit_level(-1, first) && kit_level(first, next)
}

fn kit_reader_step(access bool, ready bool) bool
	ensures
		!result || !access
{
	return kit_auth(true, access, ready, false, false, false)
		&& kit_manage(true, access, false, false)
}

fn kit_outsider_step(owner bool, agent bool, live bool) bool
	ensures
		!result
{
	return kit_manage(owner, false, agent, true) && kit_refresh(1, live, 2)
}

fn kit_refresh_step(before int, ok bool, after int) int
	ensures
		result == 0 || (ok == (before != 0) && (after == 0 || after == 2))
		result != 2
{
	return kit_result(kit_refresh(before, ok, after), false, false, true)
}

fn kit_incomplete_cache_step(saved bool, first bool, second bool) int
	ensures
		result == 0
{
	return kit_result(kit_cache(saved, first, second, false), false, false, true)
}

fn kit_revision_step(missing bool, stale bool, current bool, clean bool) int
	ensures
		(result == 1) == (missing && stale && current && clean)
		result != 2
{
	return kit_result(kit_bound(missing, stale, current), false, true, clean)
}
