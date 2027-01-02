module contracts

fn transcript_delayed_frame(older i64) bool
	requires
		older > 0
		older < 9223372036854775807
	ensures
		result
{
	next := transcript_ticket(older, 0, true)
	return transcript_frame(older, 0, true) && !transcript_frame(next, older, false)
		&& transcript_frame(next, next, false)
}

fn transcript_coalesce(older i64, newer bool) bool
	requires
		older > 0
	ensures
		result
{
	return transcript_ticket(older, older, newer) == 0
		&& !transcript_frame(0, older, true)
}

fn transcript_no_system_payload(steer bool, follow bool, reply bool, status bool, ended bool) bool
	requires
		reply || status || ended
	ensures
		!result
{
	return transcript_queue(steer, follow, reply, status, ended)
}

fn transcript_no_quote_after_short_fence(length int, shorter int, indent int) bool
	requires
		length >= 3
		shorter < length
	ensures
		!result
{
	opened := transcript_fence(0, length, false, true)
	continued := transcript_fence(opened, shorter, true, true)
	return transcript_quoted(continued, 0, indent, true)
}
