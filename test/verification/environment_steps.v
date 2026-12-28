module contracts

fn env_delivery_step(work bool, member bool, current i64, now i64, abort bool) bool
	ensures
		result == (work && member && current == 7 && now >= 20 && now < 80 && !abort)
{
	held := env_lease(true, true, true, true, true, 7, 20, 80)
	renewed := env_lease(member, true, true, work, true, current, now, 90)
	same := env_current(renewed, true, 7, current, 20, 80, now)
	return held && env_poll(false, abort, same, 3, 100) == 0
}

fn env_replaced_step(version i64, same_folder bool) bool
	ensures
		result == (version == 2 && same_folder)
{
	allowed := env_lease(true, true, true, true, true, version, 100, 200)
	current := env_current(allowed, same_folder, 2, version, 50, 150, 100)
	return env_spawn(current, true, true, false, false, 1)
}

fn env_abort_step(now i64, timeout i64) int
	ensures
		result == -3
{
	return env_poll(false, true, false, now, timeout)
}

fn env_stop_step(held bool, within bool, changed bool) int
	ensures
		result == 0
{
	failed := env_watch(false, held, within, changed) < 0
	return env_watch(failed || (held && within), true, true, true)
}

fn env_scope_step(inside bool, link bool, follow bool, size int, offset i64) bool
	ensures
		!result || (inside && (!link || follow) && size > 0 && offset >= 0 && offset < size)
{
	can_read := env_path(true, inside, link, follow, true)
	return env_read(!can_read, false, size, offset, 4096) > 0
}

fn env_restart_step(work bool, local bool, cancelled bool) bool
	ensures
		result == (work && local && !cancelled)
{
	paused := env_lookup(local,true,true,false) == 0
	live := env_lease(true,true,true,work,true,9,21,50)
	return paused && env_lookup(local,false,live,cancelled) == 1
}

fn env_tail_step(lines int, partial bool) int
	requires
		lines >= 0
		lines <= 200
	ensures
		(result == 1) == partial
		(result == 0) == !partial
{
	return env_spill(201,lines,partial,201,lines)
}
