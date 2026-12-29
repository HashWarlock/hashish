module contracts

fn session_start_revoked(explicit bool, placed bool, now int) bool
	ensures
		!result
{
	allowed := session_start_access(1, explicit, true, true, false)
	later := session_start_access(1, explicit, true, false, true)
	return session_start_result(explicit, allowed, placed, false) == 2
		&& session_start_commit(true, true, later, 1, now)
}

fn session_start_agent(work bool, intact bool, current int) bool
	ensures
		result == (work && intact && current == 3)
{
	allowed := session_start_access(2, true, true, false, true)
	later := session_start_access(2, true, true, true, work)
	return session_start_result(true, allowed, true, false) == 2
		&& session_start_commit(true, intact, later, 3, current)
}

fn session_start_device(explicit bool, preset bool, failed bool, device bool) bool
	ensures
		result == (!explicit && !preset && !failed && device)
{
	first := session_start_result(explicit, true, preset, failed)
	access := session_start_access(1, false, device, true, false)
	return first == 1 && session_start_result(false, access, true, false) == 2
}
