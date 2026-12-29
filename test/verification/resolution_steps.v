module contracts

fn source_denial_step(pin bool, allowed bool, current bool) bool
	ensures
		!result
{
	mode := source_lookup(false, allowed, pin)
	return source_export(mode, current, true, true)
}

fn source_withdrawal_step(pin bool, active bool, allowed bool, same bool) bool
	ensures
		result == (active && allowed && same)
{
	mode := source_lookup(true, true, pin)
	return source_export(mode, active, allowed, same)
}

fn source_newer_step(matches bool, fits bool, newer bool) bool
	ensures
		result == (matches && fits && newer)
{
	held := source_take(true, true, false, false)
	return source_take(matches, fits, held, newer)
}

fn source_conflicting_step(peeled bool) bool
	ensures
		!result
{
	ref := source_ref_choice(0, false, true, true, peeled)
	return source_export(2, true, true, ref == 2 || ref == 3 || ref == 4)
}

fn source_prefer_peeled_step(has_branch bool, tag bool) int
	ensures
		result == 4
{
	return source_ref_choice(3, false, has_branch, tag, true)
}

fn source_late_step(elapsed i64, size int, permitted bool) bool
	requires
		elapsed >= 30000
	ensures
		!result
{
	readable := source_readable(elapsed, 0, 0, size)
	return source_export(2, permitted, readable, true)
}
