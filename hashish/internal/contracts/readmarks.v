module contracts

// Zero is the absence of a mark. Retrying a write from a stale client
// cannot undo another device's later observation.
pub fn read_mark_next(previous int, answer int) int
	ensures
		result >= previous && result >= answer
		result == previous || result == answer
{
	if answer > previous { return answer }
	return previous
}

// This route is local to the authenticated canvas, like personal layout
// preferences. It is never a skill, an MCP operation or a room write.
pub fn read_mark_route(tool string, fields int, has_args bool, has_product bool) bool
	ensures
		result == (tool == 'vroom.seen' && fields == 3 && has_args && has_product)
{
	return has_args && has_product && fields == 3 && tool == 'vroom.seen'
}

// A rendered answer may still belong to the active transcript after a
// more recent answer arrives. It cannot acknowledge that newer revision.
pub fn read_mark_allowed(answer int, reset int, newest int, final_answer bool) bool
	ensures
		result == (final_answer && reset >= 0 && answer > reset && answer <= newest)
{
	if !final_answer || reset < 0 { return false }
	return reset < answer && answer <= newest
}

// A missing mark never draws an unread badge. Failure wins over any
// outstanding work, and work wins over a previous unread answer.
// Codes in order are 0 idle, 1 unread, 2 working, 3 failed.
pub fn session_status(failed bool, busy int, seen int, answer int) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == failed
		(result == 2) == (!failed && busy > 0)
		(result == 1) == (!failed && busy <= 0 && seen > 0 && answer > seen)
		(result == 0) == (!failed && busy <= 0 && (seen <= 0 || answer <= seen))
{
	if failed { return 3 }
	if busy > 0 { return 2 }
	if seen > 0 && answer > seen { return 1 }
	return 0
}
