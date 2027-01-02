module contracts

fn session_replacement_step(refused bool, replaced bool, resolved bool, previous_agent bool, live bool, archived bool, retiring bool, pending bool, slot int) bool
	ensures
		!result || (refused && replaced && resolved && previous_agent && live)
		!result || (!archived && !retiring && pending && slot >= 0 && slot < 4)
{
	retry := session_retry_route(refused, replaced, resolved, live, previous_agent)
	return session_resume(retry, !archived, retiring, pending, slot)
}

fn session_wrap_revocation_step(bound bool, intact bool, approved bool, count int, listed bool, workspace bool, agent bool, retiring bool) bool
	ensures
		!result || (approved && bound && intact && count >= 0 && count < 64)
		!result || (listed && !workspace && !agent && !retiring)
{
	valid := session_wrap_admit(true, bound, approved, intact, false, count)
	return session_orphan(valid, listed, true, workspace, agent, retiring)
}

fn session_wrap_duplicate_step(host bool, approved bool, intact bool, count int) bool
	ensures
		!result
{
	registered := session_wrap_admit(host, true, approved, intact, false, count)
	return registered && session_wrap_admit(host, true, approved, intact, registered, count)
}
