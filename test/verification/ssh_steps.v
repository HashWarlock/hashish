module contracts

fn ssh_changed_host_step(initial bool, matches bool, code int) bool
	ensures
		!result || (initial && matches && code == 0)
{
	start := ssh_admit(true,true,initial,true,22)
	return ssh_result(start,true,matches,true,code,true)
}

fn ssh_revoked_step(member bool, generation i64, expires i64, now i64) bool
	ensures
		!result || (member && generation == 1 && now >= 0 && now < expires)
{
	still := facet_grant(member,true,true,0,now,1,generation,expires,expires)
	return ssh_result(true,still,true,true,0,true)
}

fn ssh_reconnect_step(prior bool, fresh bool, matches bool) bool
	ensures
		result == (fresh && matches)
{
	start := ssh_admit(true,fresh,matches,true,22)
	if prior { return ssh_result(start,true,true,true,0,true) }
	return start
}

fn ssh_failed_step(ok bool, expected bool) bool
	ensures
		!result
{
	return ssh_result(ok,true,true,true,255,expected)
}

fn ssh_budget_step(elapsed i64, output int, diagnostic int) bool
	ensures
		!result || (elapsed < 12000 && output <= 64 && diagnostic <= 32768)
{
	return ssh_result(true,true,true,true,0,ssh_budget(elapsed,output,diagnostic))
}
