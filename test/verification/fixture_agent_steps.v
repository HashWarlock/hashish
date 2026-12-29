module contracts

fn fixture_agent_withdrawal(held bool, granted bool, listed bool, ended bool) bool
	ensures
		result == (held && granted && listed && !ended)
{
	offered := fixture_agent_offer(true,false,false,true,true,true,true,true)
	called := fixture_agent_offer(true,ended,false,true,listed,true,held,granted)
	return offered && called
}

fn fixture_agent_restore(owner bool, active bool, revision int) bool
	ensures
		result
{
	restore := fixture_agent_publish(active,owner,true,true,false,revision,revision)
	reopen := fixture_agent_publish(active,owner,true,false,false,revision,revision)
	return restore != 1 && (restore != 2 || reopen == 1)
}

fn fixture_agent_hold_interrupted(accepted bool, restarted bool, changed bool, aborted bool) bool
	ensures
		result == (accepted && !restarted && !changed && !aborted)
{
	begin := fixture_held_answer(true,true,false,true,false,false)
	finish := fixture_held_answer(true,!restarted,aborted,!changed,true,accepted)
	return begin == 1 && finish == 2
}
