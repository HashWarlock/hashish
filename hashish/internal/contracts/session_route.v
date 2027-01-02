module contracts

// 1 signed person, 2 session worker, 3 trusted server. The caller
// kind comes from the connection. The request cannot select it.
pub fn session_inquiry(kind int, own_caller bool, own_session bool) bool
	ensures
		result == (kind == 3 || (kind == 1 && own_caller) || (kind == 2 && own_session))
		!result || (kind >= 1 && kind <= 3)
{
	return kind == 3 || (kind == 1 && own_caller) || (kind == 2 && own_session)
}

// Only the agent placed in this live session supplies its answer.
pub fn session_agent_answer(live bool, agent bool, depth int, rank int) bool
	ensures
		result == (live && agent && depth == 0 && rank >= 1 && rank <= 4)
{
	return live && agent && depth == 0 && rank >= 1 && rank <= 4
}

// The six ticks, in order, are read, send, stop, configure, archive
// and spawn. Send and stop are for people. Spawn is for agents.
pub fn session_agent_tick(rank int, tick int, worker bool) bool
	ensures
		!result || (rank >= 1 && rank <= 4 && tick >= 1 && tick <= 6)
		result == (rank >= 1 && rank <= 4 && (tick == 1
			|| (rank >= 2 && !worker && (tick == 2 || tick == 3))
			|| (rank >= 3 && tick == 4) || (rank >= 2 && tick == 5)
			|| (rank >= 3 && worker && tick == 6)))
{
	if rank < 1 || rank > 4 { return false }
	if tick == 1 { return true }
	if tick == 2 || tick == 3 { return !worker && rank >= 2 }
	if tick == 4 { return rank >= 3 }
	if tick == 5 { return rank >= 2 }
	return tick == 6 && worker && rank >= 3
}

// 0 deny, 1 route, 2 a worker refusal visible only to an admitted person.
// A worker can use its own local objects but never enter a session route.
pub fn session_link(kind int, given bool, refused bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (kind == 3 || (kind == 1 && given && !refused))
		(result == 2) == (kind == 1 && given && refused)
		kind != 2 || result == 0
{
	if kind == 3 { return 1 }
	if kind != 1 || !given { return 0 }
	if refused { return 2 }
	return 1
}

// Admission to a contract is independent of the route. Project only
// declared ticks, preserving the order in the worker's registration.
pub fn session_object_tick(kind int, own_session bool, declared bool, given bool, tick bool) bool
	ensures
		result == (declared && (kind == 3 || (kind == 2 && own_session)
			|| (kind == 1 && given && tick)))
{
	if !declared { return false }
	if kind == 2 { return own_session }
	return kind == 3 || (kind == 1 && given && tick)
}

pub fn session_page_route(signed bool, named bool, matched bool, decision int, generation i64) bool
	ensures
		result == (signed && named && matched && decision == 1 && generation > 0)
{
	return signed && named && matched && decision == 1 && generation > 0
}

pub fn session_route_current(open bool, same bool, issued i64, current i64, ticks bool) bool
	ensures
		result == (open && same && issued > 0 && current == issued && ticks)
		!result || current > 0
{
	return open && same && issued > 0 && current == issued && ticks
}

pub fn session_method(method int, listed bool, declared bool, granted bool) bool
	ensures
		result == (method >= 0 && method <= 255 && listed && declared && granted)
{
	return method >= 0 && method <= 255 && listed && declared && granted
}
