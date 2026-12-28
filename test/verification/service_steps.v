module contracts

pub fn service_duplicate_step(admitted bool, same bool) bool
	ensures
		result
{
	running := service_state(true, true, true, true)
	plan := service_plan('start', running, admitted, same)
	return ((plan == 1) == (admitted && same)) && !service_spawn(plan, true, true)
}

pub fn service_hung_step(action string, valid bool) bool
	ensures
		result
{
	silent := service_state(true, false, false, valid)
	foreign := service_state(true, true, false, valid)
	return service_plan(action, silent, true, true) == 0 && !service_stop(silent, true, true)
		&& service_plan(action, foreign, true, true) == 0 && !service_reveal(foreign, true, true, true, true)
}

pub fn service_restart_step(matched bool, released bool) bool
	ensures
		result == (matched && released)
{
	running := service_state(true, true, true, true)
	plan := service_plan('restart', running, true, false)
	retired := service_stop(running, matched, true)
	return service_spawn(plan, released, retired)
}

pub fn service_crash_step(answered bool, valid bool, approved bool) bool
	ensures
		result
{
	dead := service_state(false, answered, true, valid)
	return !service_reveal(dead, true, true, true, true)
		&& (service_spawn(service_plan('start', dead, approved, false), true, false) == approved)
}

pub fn service_cancel_step(elapsed i64, authorized bool, fresh bool) bool
	ensures
		result
{
	if service_wait(elapsed, 30000, false) { return true }
	return !service_boot(true, true, false, authorized) && service_poll(authorized, false, fresh, true) == 0
}

pub fn service_logout_step(held bool, matched bool) bool
	ensures
		result
{
	state := service_state(held, true, matched, true)
	return service_plan('restart', state, false, true) == 0 && service_plan('start', state, false, true) == 0
		&& !service_reveal(state, false, true, true, true) && service_plan('stop', 1, false, false) == 3
}
