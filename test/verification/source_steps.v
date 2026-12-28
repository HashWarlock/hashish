module contracts

fn source_shadow_step(app bool, file bool, allowed bool) int
	ensures
		result == 1
{
	layer := source_layer(app, file, true)
	admitted := allowed && source_running(true, true, true, false, true)
	return source_action(layer, admitted, true, false, false)
}

fn source_unshadow_step(complete bool, exact bool) bool
	ensures
		result == (complete && exact)
{
	layer := source_layer(true, false, false)
	step := source_case(layer, 2, true, false, true, complete)
	return source_running(true, complete, false, step == 4, exact)
}

fn source_adopt_step(on_disk bool) int
	ensures
		(result == 3) == on_disk
		(result == 1) == !on_disk
{
	active := source_running(true, on_disk, false, true, true)
	return source_action(1, active, active, false, true)
}

fn source_stop_step(deps bool, chosen bool) int
	ensures
		(result == 4) == (deps && chosen)
		(result == 1) == (!deps || !chosen)
{
	whole := source_whole(true, true, deps, false, false)
	eligible := source_candidate(true, true, whole, true, chosen)
	return source_action(1, eligible, false, false, true)
}

fn source_missing_step(pending_remove bool, complete bool) int
	ensures
		result == 2
{
	// A committed target survives either a failed removal or a lost install.
	target := pending_remove || !complete
	return source_case(1, 1, true, target, true, false)
}

fn source_lost_step(running bool, valid bool) bool
	ensures
		!result
{
	return source_fallback(source_layer(true, false, false), 2, running, valid)
}

fn source_replaced_step(was_running bool, valid bool) bool
	ensures
		result == (was_running && valid)
{
	return source_fallback(2, 2, was_running, valid)
}

fn source_review_step(revision int, exact bool, stable bool) int
	ensures
		(result > 0) == (revision >= 0 && revision <= 2147483645 && exact && stable)
		result == 0 || result == revision + 2
{
	staged := source_begin(revision, exact, true)
	return source_finish(staged, staged, true, stable)
}

fn source_stale_step(revision int, observed int) int
	ensures
		result == 0 || observed == revision
{
	return source_finish(revision, observed, true, true)
}
