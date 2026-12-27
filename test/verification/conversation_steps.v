module contracts

pub fn agent_creation_step(built bool, hooks bool, applied bool, initialized bool,
	allowed bool, open bool, start i64, current i64) bool
	ensures
		result == (built && hooks && applied && initialized && allowed && open
			&& start > 0 && start == current)
{
	a := agent_stage(1,built)
	b := agent_stage(a,hooks)
	c := agent_stage(b,applied)
	d := agent_stage(c,initialized)
	return agent_publish(d,allowed,open,start,current)
}

pub fn agent_fork_step(source i64, seq i64, latest i64, visible bool, allowed bool) i64
	ensures
		result == 0 || (allowed && visible && result == seq && seq > 0 && seq <= latest)
		(result > 0) == (source > 0 && seq > 0 && seq <= latest && visible && allowed)
{
	point := agent_point(visible,source,seq,latest)
	if agent_origin(true,point > 0,true,true,allowed) != 3 { return 0 }
	return point
}

pub fn agent_replace_step(turns i64, clear bool) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == (!clear && turns >= 1 && turns <= 9007199254740991)
		(result == 2) == clear
{
	action := agent_field(true,clear,agent_count(turns,true))
	if agent_field(false,true,false) == 1 { return action }
	return 0
}

pub fn agent_revoke_step(registered bool, allowed bool, enabled bool, caller bool,
	loaded bool, revoked bool) bool
	ensures
		result == (registered && allowed && enabled && caller && loaded && !revoked)
{
	selected := agent_callable(registered,allowed,enabled,caller)
	return agent_callable(registered,!revoked,selected && loaded,caller)
}
