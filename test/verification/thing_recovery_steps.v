module contracts

fn thing_fifth_interruption(crashes int, changed bool, same_process bool, available bool) int
	requires
		crashes >= 0 && crashes < 5
	ensures
		available || result == 0
		!available || crashes >= 4 || result == 1
		crashes != 4 || !same_process || changed || result == 0
		result != 2 || (available && crashes == 4 && changed && same_process)
{
	action, count := job_restore(2, crashes, true)
	chained := thing_job_chain(true, action == 7, action == 7, count, true, true)
	return thing_hook_gate(chained && same_process, false, changed, available)
}

fn thing_reloaded_store(passed bool, present bool, same_code bool) int
	ensures
		!present || !passed || result == 1
		passed || !same_code || result == 0
		present || result == 0
{
	return thing_hook_gate(true, passed, !same_code, present)
}

fn thing_rejected_edit(live bool, allowed bool, expected int, current int) int
	ensures
		result == 0
{
	revision := thing_hook_edit(live, allowed, expected, current, false)
	return thing_hook_gate(true, false, revision > 0, true)
}

fn thing_old_reply(live bool, allowed bool, ok bool, ticket i64, old i64, stopped bool) int
	ensures
		!stopped || result == 0
		old == ticket || result == 0
		allowed || result == 0
		result == 0 || (live && ticket > 0 && !stopped)
{
	valid := job_token(stopped, ticket, old, 2, 2)
	return thing_hook_result(live, !stopped, valid, allowed, ok)
}

fn thing_next_retry(now i64, previous int) i64
	requires
		now >= 0 && now <= 9007199254680991
		previous >= 0 && previous <= 60000
	ensures
		result > now
		result <= now + 60000
		previous != 0 || result == now + 1000
{
	delay := thing_retry_delay(previous)
	return thing_retry_time(now, delay)
}
fn thing_cleanup_after_reply(index int, owners int, current bool, allowed bool, success bool) int
	requires
		owners >= 0 && owners <= 32
		index >= 0 && index <= owners
	ensures
		result >= 0 && result <= owners + 1
		(current && allowed) || result == index
		!current || !allowed || success || result == 0
		result <= owners || (current && allowed && success && index == owners)
{
	decision := thing_hook_result(true, true, current, allowed, success)
	if decision == 0 { return index }
	return thing_retire_step(index, owners, decision == 1)
}
