module contracts

fn info_transcript_only_cannot_open(session bool, live bool, read bool) int
	ensures
		result == 0
{
	return info_disclosure(info_access(live, session, read, false), true, true, true, true)
}

fn info_withdraw_after_request(configure bool, live bool, session bool) bool
	ensures
		!result
{
	first := info_disclosure(info_access(live, session, true, configure), true, true, false, true)
	reply := info_disclosure(info_access(live, session, true, false), true, true, true, true)
	return first == 2 && reply == 3
}

fn info_hide_after_request(ready bool, current bool) int
	ensures
		result == 1
{
	return info_disclosure(true, true, false, ready, current)
}

fn info_late_entry_after_switch(shown bool) int
	ensures
		result != 3
{
	return info_disclosure(true, true, shown, true, false)
}

fn info_allows_current_answer() int
	ensures
		result == 3
{
	return info_disclosure(info_access(true, true, true, true), true, true, true, true)
}

fn info_initial_page_stops(oldest i64, more bool) bool
	ensures
		!result
{
	return info_earlier(0, oldest, more)
}

fn info_reset_then_model(model bool) int
	ensures
		(model && result == 0) || (!model && result == 2)
{
	first := info_boundary(0, true, false, false)
	last := info_boundary(first, false, true, false)
	return info_boundary(last, false, false, model)
}

fn info_task_burst_settled(elapsed i64) bool
	ensures
		result == (elapsed >= 600)
{
	return info_refresh(false, true, elapsed)
}
