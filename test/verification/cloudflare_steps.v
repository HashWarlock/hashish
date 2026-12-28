module contracts

// Compose the worker gates with the same migration and publication
// decisions compiled into the storage module.
fn cf_upgrade_step(version int, exact bool, singleton bool, one bool) int
	ensures
		result >= -1 && result <= 3
		(result == 0) == (singleton && exact && version == 3)
		(result > 0) == (singleton && exact && version >= 0 && version < 3 && one)
		result <= 0 || result == version + 1
{
	saved := cf_version(true, singleton, exact, version)
	step := pi_schema_step(saved, saved >= 0, true)
	if step <= 0 { return step }
	if !cf_advanced(saved, step, one) { return -1 }
	return step
}

fn cf_legacy_step(first bool, second bool) bool
	ensures
		result == (first && second)
{
	next := cf_upgrade_step(1, true, true, first)
	last := cf_upgrade_step(next, true, true, second)
	return next == 2 && last == 3 && cf_upgrade_step(last, true, true, false) == 0
}

fn cf_release_step(holding bool, closed bool, settled bool) bool
	ensures
		result == (!closed && !settled)
{
	queued := cf_enqueue(holding, true)
	return queued && cf_admit(closed, false, false) && cf_admit(false, true, !settled)
}

fn cf_rollback_step(failure bool, writing bool, complete bool) int
	ensures
		(result == 1) == (complete && !failure && !writing)
		!failure || result == 0
{
	keep := idb_refuse(true, writing, failure)
	return idb_receipts(complete, !keep, 1, 2)
}

fn cf_wrapped_integer_step(wrapped i64) bool
	ensures
		!result
{
	return cf_bind_integer(false, wrapped)
}
