module contracts

// Authorization is checked before dispatch and again at the last handoff.
// A grant observed after a clock rollback or an expired original lease
// cannot release the response, even when the new grant would allow a call.
pub fn plugin_reply_step(start i64, end i64, use_until i64, call_until i64,
	new_use i64, new_call i64, closed bool) bool
	ensures
		result == (start > 0 && end >= start && end < use_until && end < call_until
			&& end < new_use && end < new_call && !closed)
		!result || (start < call_until && end < new_call && !closed)
{
	original := plugin_lease(start, use_until, call_until, true)
	if original == 0 { return false }
	current := plugin_lease(end, new_use, new_call, true)
	return plugin_publish(start, end, original, current, closed)
}

// A second close can neither release the pipes early nor release twice.
pub fn plugin_close_step(busy bool, failed bool) bool
	ensures
		result
{
	closing := plugin_release(false, busy, false, false)
	repeated := plugin_release(true, busy, false, false)
	end := plugin_release(true, busy, true, failed)
	return repeated == 0 && ((closing == 2 && end == 0) || (closing == 1 && end == 2))
}

pub fn plugin_order_step(first int, second int, last int, ticket bool) bool
	ensures
		result == (first == 3 && second == 4 && last == 5 && ticket)
{
	return plugin_frame(true, 0, first, true) && plugin_frame(true, 1, second, ticket)
		&& plugin_frame(true, 2, last, true)
}
