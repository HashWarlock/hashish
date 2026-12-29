module contracts

fn fixture_refollow_after_gap(allowed bool, old i64, skipped i64, current i64, marker i64) bool
	ensures
		!result || (allowed && current > old && marker == current)
		!result || (marker != old && marker != skipped)
{
	drop := fixture_follow(allowed,true,true,0,old,skipped)
	restart := fixture_follow(allowed,drop,true,1,skipped,current)
	return fixture_stream_take(restart,true,current,marker)
}

fn fixture_stream_revoked_under_pressure(events bool, still_live bool, count i64) bool
	ensures
		result == (still_live && count >= 1 && ((events && count <= 32) || (!events && count == 1)))
{
	pending := if events { 32 } else { 2 }
	remaining := fixture_stream_ack(events,pending,count)
	return fixture_stream_push(true,true,still_live,events,remaining)
}

fn fixture_stream_no_ack_replay(events bool, sent int) bool
	ensures
		result
{
	remaining := fixture_stream_ack(events,sent,sent)
	return fixture_stream_ack(events,remaining,1) == -1
}
