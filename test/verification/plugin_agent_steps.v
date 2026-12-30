module contracts

fn agent_plugin_case_wrong_principal(lease i64) bool
	ensures
		!result
{
	return plugin_agent_worker(true, true, false, true, lease, lease)
}

fn agent_plugin_case_wrong_session(lease i64) bool
	ensures
		!result
{
	return plugin_agent_worker(true, true, true, false, lease, lease)
}

fn agent_plugin_case_not_worker(lease i64) bool
	ensures
		!result
{
	return plugin_agent_worker(true, false, true, true, lease, lease)
}

fn agent_plugin_case_lease_replaced(a i64, b i64) bool
	requires
		a != b
	ensures
		!result
{
	return plugin_agent_worker(true, true, true, true, a, b)
}

fn agent_plugin_case_revoked(a i64, b i64) bool
	requires
		a != b
	ensures
		!result
{
	return plugin_agent_access(true, true, true, true, false, true, a, b)
}

fn agent_plugin_case_no_work(g i64, restart bool) bool
	ensures
		!result
{
	return plugin_agent_access(true, false, true, true, restart, true, g, g)
}

fn agent_plugin_case_no_broker(g i64, restart bool) bool
	ensures
		!result
{
	return plugin_agent_access(true, true, false, true, restart, true, g, g)
}

fn agent_plugin_case_tool_off(g i64) bool
	ensures
		!result
{
	return plugin_agent_access(true, true, true, false, false, true, g, g)
}

fn agent_plugin_case_subagent_restart(g i64) bool
	ensures
		!result
{
	return plugin_agent_access(true, true, true, true, true, false, g, g)
}

fn agent_plugin_case_approved_call(g i64, lease i64) bool
	requires
		g > 0 && lease > 0
	ensures
		result
{
	return plugin_agent_access(plugin_agent_worker(true, true, true, true, lease, lease), true, true, true, true, true, g, g)
}

fn agent_plugin_case_new_call(apply bool, restart bool) int
	requires
		!apply || !restart
	ensures
		result == 0
{
	return plugin_agent_resume(true, true, 0, apply, restart)
}

fn agent_plugin_case_mismatched_request(phase int) int
	ensures
		result == -1
{
	return plugin_agent_resume(true, false, phase, false, true)
}

fn agent_plugin_case_no_reissue(phase int, apply bool, restart bool) int
	requires
		phase > 0
	ensures
		result != 0
{
	return plugin_agent_resume(true, true, phase, apply, restart)
}

fn agent_plugin_case_unrelated_release() int
	ensures
		result == -1
{
	return plugin_agent_resume(true, true, 3, false, false)
}

fn agent_plugin_case_initial_claim(apply bool, restart bool) bool
	requires
		!apply || !restart
	ensures
		result
{
	return plugin_agent_transition(true, true, 0, 0, 1, apply, restart)
}

fn agent_plugin_case_stale_claim(current int, expected int, next int) bool
	requires
		current != expected
	ensures
		!result
{
	return plugin_agent_transition(true, true, current, expected, next, true, false)
}

fn agent_plugin_case_reentry(current int, apply bool, restart bool) bool
	requires
		current > 0
	ensures
		!result
{
	return plugin_agent_transition(true, true, current, current, 1, apply, restart)
}

fn agent_plugin_case_terminal(phase int, next int, restart bool) bool
	requires
		phase == 2 || phase == 3 || phase == 5 || phase == 6
	ensures
		!result
{
	return plugin_agent_transition(true, true, phase, phase, next, false, restart)
}

fn agent_plugin_case_lost_replay(phase int, next int) bool
	ensures
		!result
{
	return plugin_agent_transition(false, true, phase, phase, next, false, true)
}

fn agent_plugin_case_substitute(phase int, next int) bool
	ensures
		!result
{
	return plugin_agent_transition(true, false, phase, phase, next, false, true)
}

fn agent_plugin_case_no_early_success() bool
	ensures
		!result
{
	return plugin_agent_transition(true, true, 1, 1, 5, false, true)
}

fn agent_plugin_case_start_once() bool
	ensures
		result
{
	return plugin_agent_transition(true, true, 1, 1, 4, false, true)
}

fn agent_plugin_case_no_restart_again() bool
	ensures
		!result
{
	return plugin_agent_transition(true, true, 4, 4, 4, false, true)
}

fn agent_plugin_case_after_restart() bool
	ensures
		result
{
	return plugin_agent_transition(true, true, 4, 4, 5, false, true)
}

fn agent_plugin_case_same_process(origin i64, now i64) int
	requires
		origin > 0 && now >= origin && now - origin < 120000
	ensures
		result == 0
{
	return plugin_agent_restart(origin, origin, origin, now)
}

fn agent_plugin_case_exact_deadline() int
	ensures
		result == 2
{
	return plugin_agent_restart(1, 1, 100, 120100)
}

fn agent_plugin_case_clock_regression(sent i64, now i64) int
	requires
		now < sent
	ensures
		result == -1
{
	return plugin_agent_restart(1, 1, sent, now)
}

fn agent_plugin_case_timely_restart() int
	ensures
		result == 1
{
	return plugin_agent_restart(1, 120099, 100, 150000)
}

fn agent_plugin_case_other_process(a i64, b i64) bool
	requires
		a != b
	ensures
		!result
{
	return plugin_agent_confirm(true, true, true, 1, 1, a, b)
}

fn agent_plugin_case_other_origin(a i64, b i64) bool
	requires
		a != b
	ensures
		!result
{
	return plugin_agent_confirm(true, true, true, a, b, 200, 200)
}

fn agent_plugin_case_other_receipt(a i64, b i64) bool
	ensures
		!result
{
	return plugin_agent_confirm(true, true, false, a, a, b, b)
}

fn agent_plugin_case_confirmed(a i64, b i64) bool
	requires
		a > 0 && b > a
	ensures
		result
{
	return plugin_agent_confirm(true, true, true, a, a, b, b)
}

fn agent_plugin_case_replaced() int
	ensures
		result == 3
{
	return plugin_agent_outcome(true, true, true, false)
}

fn agent_plugin_case_interrupted() int
	ensures
		result == 6
{
	return plugin_agent_outcome(true, false, true, false)
}

fn agent_plugin_case_lost_reply(apply bool) int
	ensures
		result == 6
{
	return plugin_agent_outcome(true, apply, false, false)
}

fn agent_plugin_case_no_late_claim(apply bool, released bool, replied bool) int
	ensures
		result == 6
{
	return plugin_agent_outcome(false, apply, released, replied)
}

fn agent_plugin_case_hidden_server(is_lock bool, boolean bool) bool
	ensures
		!result
{
	return plugin_agent_visible(false, is_lock, boolean)
}

fn agent_plugin_case_opaque_value(boolean bool) bool
	ensures
		!result
{
	return plugin_agent_visible(true, false, boolean)
}

fn agent_plugin_case_visible_policy() bool
	ensures
		result
{
	return plugin_agent_visible(true, true, true)
}

fn agent_plugin_case_other_page(n int) bool
	ensures
		!result
{
	return plugin_agent_page(true, false, n)
}

fn agent_plugin_case_page_limit(n int) bool
	requires
		n >= 20
	ensures
		!result
{
	return plugin_agent_page(false, true, n)
}

fn agent_plugin_case_page_twentieth() bool
	ensures
		result
{
	return plugin_agent_page(true, true, 19)
}
