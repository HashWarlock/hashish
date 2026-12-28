module contracts

pub fn apply_replacement_step(bound bool, serialized bool, fresh bool, changed bool) bool
	ensures
		result
{
	state := service_state(true, true, true, true)
	ready := apply_admit(state, bound, false, serialized, fresh)
	return !apply_swap(ready, true, changed) && !service_spawn(service_plan('apply', state, true, bound), true, true)
}

pub fn apply_replay_step(bound bool, current bool, serialized bool) bool
	ensures
		result
{
	return !apply_admit(1, bound, current, serialized, false)
		&& !apply_admit(2, bound, current, serialized, true)
		&& !apply_admit(0, bound, current, serialized, true)
}

pub fn apply_repair_step(changed bool, denied bool, matches bool) bool
	ensures
		result
{
	admitted := apply_admit(1, true, true, true, true)
	return !apply_swap(admitted, false, changed)
		&& (apply_swap(admitted, true, changed) == changed)
		&& (apply_base(true, true, matches) == !matches)
		&& ((policy_pending(true, false, denied) == 1) == denied)
}

pub fn apply_file_conflict_step(app bool, locked bool) bool
	ensures
		result
{
	source := plugin_source(false, false, false, true, true, app)
	return policy_entry(true, true, true, locked) == 2 && ((source == 4) == app) && ((source == 5) == !app)
}

pub fn apply_deny_step(on bool, off bool, app bool, granted bool, search bool) bool
	ensures
		result
{
	source := plugin_source(false, true, false, on, off, app)
	return source == 1 && !policy_write(source == 1, true, true)
		&& !policy_access(granted, source != 1, true, search) && !policy_deny(true, true, false, false)
}

pub fn apply_no_grant_step(context bool, search bool, selected bool, required bool) bool
	ensures
		result
{
	return !policy_access(false, selected, context, search)
		&& !policy_access(true, selected, true, false)
		&& policy_pending(false, required, false) == 2
		&& !apply_reply(2, false, false, false, true, 0)
}
