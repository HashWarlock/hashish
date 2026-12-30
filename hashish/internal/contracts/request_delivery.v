module contracts

// A session selector narrows an authenticated worker's authority.
pub fn request_worker(signed_worker bool, same_session bool, named bool) bool
	ensures
		result == (signed_worker && same_session && named)
{
	return signed_worker && same_session && named
}

// Both the requesting session and the addressed workspace must permit
// an ordinary worker raise, including on the writer's final turn.
pub fn worker_ask(signed_worker bool, live bool, own int, target int) bool
	ensures
		result == (signed_worker && live && own >= 2 && own <= 4 && target >= 2 && target <= 4)
{
	return signed_worker && live && own >= 2 && own <= 4 && target >= 2 && target <= 4
}

// Status is visible to the asking session. Withdrawal also needs a
// worker origin, except for the built-in Question's legacy rows.
pub fn worker_request_access(bound bool, same_asker bool, withdraw bool, question bool, origin bool) bool
	ensures
		result == (bound && same_asker && (!withdraw || question || origin))
{
	return bound && same_asker && (!withdraw || question || origin)
}

// Keep receipt matching for pre-delivery custom forms. A Question keyed
// by the host does not acquire a worker origin on a later worker retry.
pub fn worker_receipt(keyed bool, question bool, had_origin bool, same_call bool) bool
	ensures
		result == (keyed && ((!question && !had_origin) || same_call))
{
	return keyed && ((!question && !had_origin) || same_call)
}

// Newest first by timestamp and then request id. Cursor comparison uses
// the same pair for open and closed sets. Equal boundaries are excluded.
pub fn session_request_after(stamp i64, cursor i64, lower_id bool) bool
	ensures
		result == (stamp > 0 && cursor >= 0 && (cursor == 0 || stamp < cursor || (stamp == cursor && lower_id)))
{
	if stamp < 1 || cursor < 0 { return false }
	return cursor == 0 || stamp < cursor || (stamp == cursor && lower_id)
}

// First placement and settlement have independent durable states.
// 0 absent, 1 pending, 2 delivered, 3 destination gone.
pub fn request_pending(origin bool, settled bool, closed bool, departed bool) bool
	ensures
		result == (origin && !departed && (!settled || closed))
{
	return origin && !departed && (!settled || closed)
}

pub fn request_ack(state int, current bool, success bool, gone bool) int
	ensures
		result == state || (state == 1 && current && success)
		state != 1 || !current || !success || ((gone && result == 3) || (!gone && result == 2))
		state != 1 || (result >= 1 && result <= 3)
{
	if state != 1 || !current || !success { return state }
	if gone { return 3 }
	return 2
}

// Payload selection happens at the trusted bridge, never in a retry
// record. 0 suppress, 1 reference, 2 checked Question answer, 3 task wake,
// 4 task wake carrying the resolved result.
pub fn request_payload(pending bool, retained bool, settlement bool, question bool, task bool, resolved bool, valid_answer bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!pending || !retained)
		(result == 2) == (pending && retained && settlement && question && resolved && valid_answer)
		(result == 4) == (pending && retained && settlement && !question && task && resolved)
		(result == 3) == (pending && retained && settlement && !question && task && !resolved)
		settlement || result <= 1
{
	if !pending || !retained { return 0 }
	if !settlement { return 1 }
	if question {
		if resolved && valid_answer { return 2 }
		return 1
	}
	if !task { return 1 }
	if resolved { return 4 }
	return 3
}
