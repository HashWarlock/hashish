module contracts

// Vroom frame ownership. A ticket names one pending render only. A later
// callback from a cancelled or settled frame cannot drain newer changes.
pub fn transcript_frame(pending i64, offered i64, settle bool) bool
	ensures
		result == (pending > 0 && (settle || pending == offered))
{
	return pending > 0 && (settle || pending == offered)
}

// Return zero to coalesce. Exhaustion fails closed instead of reusing IDs.
pub fn transcript_ticket(last i64, pending i64, dirty bool) i64
	ensures
		result >= -1
		(result == 0) == (!dirty || pending > 0)
		(result == -1) == (dirty && pending <= 0 && (last < 0 || last == 9223372036854775807))
		result <= 0 || (last >= 0 && last < 9223372036854775807 && result == last + 1)
{
	if !dirty || pending > 0 { return 0 }
	if last < 0 || last == 9223372036854775807 { return -1 }
	return last + 1
}

pub fn transcript_queue(steer bool, follow_up bool, reply bool, status bool, ended bool) bool
	ensures
		result == ((steer || follow_up) && !reply && !status && !ended)
{
	return (steer || follow_up) && !reply && !status && !ended
}

pub fn transcript_reuse(held bool, inputs_match bool) bool
	ensures
		result == (held && inputs_match)
{
	return held && inputs_match
}
