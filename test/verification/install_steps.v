module contracts

fn install_torn_lock_step(changed bool, latched bool, table bool) int
	ensures
		result == 1
{
	locked := install_lock(true, false, table, true, true)
	return install_action(true, true, locked, changed, latched)
}

fn install_scope_step(locked bool, changed bool, latched bool, count int) bool
	ensures
		!result
{
	action := install_action(true, false, locked, changed, latched)
	return install_commit(action, count, count)
}

fn install_workspace_step(first bool, second bool, root bool, changed bool) int
	ensures
		(result == 3) == (first && second && root && !changed)
		result == 1 || (first && second && root)
{
	a := install_evidence(root, true, first)
	b := install_evidence(a, true, second)
	locked := install_lock(true, true, true, true, b)
	return install_action(true, true, locked, changed, false)
}

fn install_external_step(seen bool, before bool, after bool, equal bool) int
	ensures
		(result == 2) == (seen && (before != after || (before && !equal)))
		result == 2 || result == 3
{
	change := install_changed(true, seen, before, after, equal)
	return install_action(true, true, true, change, false)
}

fn install_fresh_step(external bool, previously bool, current bool, equal bool) int
	ensures
		result == 3
{
	change := install_changed(external, !external, previously, current, equal)
	return install_action(true, true, install_lock(false, false, false, false, false), change, true)
}

fn install_restart_step(loaded bool, now bool, equal bool, enabled bool) int
	ensures
		(result == 2) == (loaded != now || (loaded && !equal))
		result != 3
{
	changed := install_changed(true, true, loaded, now, equal)
	full := install_action(true, true, true, changed, false)
	return install_action(true, false, true, enabled, full == 2)
}

fn install_revoke_step(start bool, stable bool, locked bool, changed bool) bool
	ensures
		!result
{
	action := install_action(true, true, locked, changed, false)
	return install_commit(action, 1, 1) && install_publish(start, false, stable)
}

fn install_incomplete_step(ok bool, worker bool, grant bool, stable bool) bool
	ensures
		result == (ok && grant && stable)
{
	success := install_failure(ok, worker) == 0
	count := if success { 2 } else { 1 }
	return install_commit(3, 2, count) && install_publish(true, grant, stable)
}

fn install_required_step(known bool, permitted bool, extra int) bool
	ensures
		!result
{
	return install_target(known, false, permitted, extra)
}
