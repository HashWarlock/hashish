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

fn fixture_agent_edit_guard(active bool, owner bool, following bool, ended bool, stopped bool,
	current int, expected int, known bool, valid bool) bool
	ensures
		result == (active && owner && following && !ended && !stopped && current >= 0
			&& current < 2147483647 && current == expected && known && valid)
{
	mode := fixture_agent_publish(active, owner, following, ended, stopped, current, expected)
	return fixture_agent_edit(mode, known, valid)
}

fn fixture_agent_edit_replay(version int) bool
	ensures
		!result
{
	first := fixture_agent_publish(true, true, true, false, false, version, version)
	if !fixture_agent_edit(first, true, true) { return false }
	again := fixture_agent_publish(true, true, true, false, false, version + 1, version)
	return fixture_agent_edit(again, true, true)
}
