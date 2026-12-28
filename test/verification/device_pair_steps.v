module contracts

fn pair_issue_step(host bool, method string, primary bool, tokens int, count int, current bool) bool
	ensures
		!result || (host && method == 'POST' && primary && current && count < 8)
		tokens == 0 || !result
{
	route := pair_route(host, method, '/pair/issue')
	return pair_authorized(route, true, true, primary, 1, tokens, 0) && pair_capacity(count, current)
}

fn pair_switch_step(pending bool, same bool, issued i64, now i64, checked i64) bool
	ensures
		!result || (pending && same && issued >= 0 && now >= issued && checked >= now)
		!result || checked - issued < 600000
{
	deadline := pair_deadline(issued)
	_, fresh := pair_consume(pending, true, issued, deadline, now)
	return pair_install(fresh, same, true, true, now, checked, deadline)
}

fn pair_replay_step(issued i64, first i64, second i64, present bool) bool
	ensures
		!result
{
	deadline := pair_deadline(issued)
	spent, fresh := pair_consume(present, true, issued, deadline, first)
	_, replay := pair_consume(present && !spent, true, issued, deadline, second)
	return fresh && replay
}

fn pair_wrong_token_step(issued i64, first i64, second i64) bool
	ensures
		result == (issued >= 0 && issued <= 9223372036854175807
			&& second >= issued && second < issued + 600000)
{
	deadline := pair_deadline(issued)
	spent, _ := pair_consume(true, false, issued, deadline, first)
	_, again := pair_consume(!spent, true, issued, deadline, second)
	return again
}

fn pair_revoked_step(api bool, known bool, same bool) bool
	ensures
		!result
{
	return pair_access(api, known, false, same)
}

fn pair_no_chain_step(issued bool, user bool, present bool) bool
	ensures
		!result
{
	child := pair_access(true, issued, present, user)
	route := pair_route(true, 'POST', '/pair/issue')
	return child && pair_authorized(route, true, true, false, 1, 0, 0)
}

fn pair_expired_during_refresh_step(start i64, now i64, checked i64) bool
	ensures
		!result || checked < start + 600000
{
	end := pair_deadline(start)
	_, fresh := pair_consume(true, true, start, end, now)
	return pair_install(fresh, true, true, true, now, checked, end)
}

fn pair_leak_step(launcher bool, token bool, child bool) bool
	ensures
		!result
{
	return pair_payload(launcher, token, child) && (launcher || token || child)
}
