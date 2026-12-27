module contracts

// A creation can only use the agent of a visible source entry or the
// current agent of the task owner. A fork wins over task inheritance.
// 0 refuse, 1 empty, 2 owner, 3 historical.
pub fn agent_origin(fork bool, visible bool, owned bool, owner_valid bool, allowed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!allowed || (fork && !visible) || (owned && !owner_valid))
		result != 1 || (!fork && !owned)
		result != 2 || (!fork && owned)
		result != 3 || (fork && visible)
{
	if !allowed || (owned && !owner_valid) { return 0 }
	if fork {
		if !visible { return 0 }
		return 3
	}
	if owned { return 2 }
	return 1
}

// Only the creation callback sees the inherited draft before the change.
// Stages are built-ins, callbacks, agent change, initializer, publication.
pub fn agent_stage(stage int, ok bool) int
	ensures
		result >= 0 && result <= 5
		(result == 0) == (!ok || stage < 1 || stage > 4)
		result == 0 || result == stage + 1
{
	if !ok || stage < 1 || stage > 4 { return 0 }
	return stage + 1
}

pub fn agent_publish(stage int, allowed bool, open bool, start i64, current i64) bool
	ensures
		result == (stage == 5 && allowed && open && start > 0 && start == current)
{
	if stage != 5 || !allowed || !open { return false }
	return start > 0 && current == start
}

// Missing fields retain their value. An explicit null removes a field.
// Invalid changes reject the entire draft. 1 retain, 2 clear, 3 replace.
pub fn agent_field(present bool, clear bool, valid bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == !present
		(result == 2) == (present && clear)
		(result == 3) == (present && !clear && valid)
		(result == 0) == (present && !clear && !valid)
{
	if !present { return 1 }
	if clear { return 2 }
	if valid { return 3 }
	return 0
}

// Token counts include zero. Turn counts begin at one.
pub fn agent_count(value i64, turns bool) bool
	ensures
		result == (value >= 0 && value <= 9007199254740991 && (!turns || value > 0))
{
	if value < 0 || value > 9007199254740991 { return false }
	return !turns || value != 0
}

// A stored preference cannot enable an unregistered or unauthorized tool.
pub fn agent_callable(registered bool, allowed bool, selected bool, caller bool) bool
	ensures
		result == (registered && allowed && selected && caller)
{
	if !registered || !allowed { return false }
	return selected && caller
}

pub fn agent_point(visible bool, source i64, seq i64, latest i64) i64
	ensures
		result == 0 || (visible && result == seq && seq > 0 && seq <= latest && source > 0)
		(result > 0) == (visible && source > 0 && seq > 0 && seq <= latest)
{
	if !visible || source <= 0 || seq <= 0 || seq > latest { return 0 }
	return seq
}
