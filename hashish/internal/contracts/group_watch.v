module contracts

// A role can reach only its own workspace and descendants. Two rows
// need to meet at the deeper end of one path, never in sibling branches.
pub fn watch_meeting(caller bool, target bool, under_caller bool, under_target bool) bool
	ensures
		result == ((caller && under_target) || (target && under_caller))
		!result || (caller || target)
		!result || (under_target || under_caller)
{
	return (caller && under_target) || (target && under_caller)
}

// Workers have no owner or membership fallback. The session must be
// live and hold Admin at the workspace that manages this group.
pub fn watch_worker(live bool, managed bool, admin bool) bool
	ensures
		result == (live && managed && admin)
		!result || live
{
	return live && managed && admin
}

// Only named worker actions are bound. Removing the whole group is
// a separate workspace action that requires a signed-in person.
pub fn watch_action(worker bool, signed bool, live bool, action int) bool
	ensures
		result == (signed && live && action >= 1 && action <= 4 && (!worker || action < 4))
		!result || signed
		!worker || !result || (action >= 1 && action <= 3)
{
	return signed && live && action >= 1 && action <= 4 && (!worker || action < 4)
}

// A missed revision or a change to an authority dependency invalidates
// the answer. A different party's leaf placement alone cannot do so.
pub fn watch_refresh(missed bool, party bool, line bool, timer bool) bool
	ensures
		result == (missed || party || line || timer)
		!missed || result
{
	return missed || party || line || timer
}

// A watch remains attached across loss of access. Never silently drop
// an event when a slow reader exhausts its queue. 0 end, 1 keep, 2 emit.
pub fn watch_event(open bool, signed bool, changed bool, queued int) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (open && signed && queued >= 0 && queued <= 128)
		(result == 2) == (open && signed && changed && queued >= 0 && queued < 128)
		(result == 1) == (open && signed && !changed && queued >= 0 && queued <= 128)
		result != 2 || queued + 1 <= 128
{
	if !open || !signed || queued < 0 || queued > 128 { return 0 }
	if !changed { return 1 }
	return if queued < 128 { 2 } else { 0 }
}

// Within one held group the key includes the person and source.
// Never reuse a cached label after a rename or a denial.
pub fn watch_row(visible bool, same_key bool, same_name bool) bool
	ensures
		result == (visible && same_key && same_name)
		!result || (visible && same_name)
{
	return visible && same_key && same_name
}
