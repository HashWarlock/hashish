module contracts

fn search_large_first_message(size i64) bool
	requires
		size > 262144
	ensures
		result
{
	return !search_flush(0, size) && search_flush(size, 1)
}

fn search_fill_then_continue(next i64) int
	requires
		next > 8 && next <= 9007199254740991
	ensures
		result == 1
{
	return search_receipt(7, 8, 8, next, true, true)
}

fn search_advanced_outside_page(ack i64) int
	requires
		ack > 40 && ack <= 9007199254740991
	ensures
		result == 2
{
	return search_receipt(7, 8, ack, 40, false, true)
}

fn search_lost_or_late_response(ack i64, generation bool) int
	requires
		ack < 22 || !generation
	ensures
		result == 0
{
	return search_receipt(15, 22, ack, 35, false, generation)
}

fn search_terminal_receipt(through i64) int
	requires
		through > 100 && through <= 9007199254740991
	ensures
		result == 3
{
	return search_receipt(100, through, through, through, false, true)
}

fn search_restored_tail(held i64, tail i64, same bool) i64
	requires
		tail > 0 && tail < held && held <= 9007199254740991
	ensures
		result == 0 || (result > 0 && result < held)
		same || result == 0
		!same || result == tail
{
	cut := search_repair_cut(held, tail, same)
	if !history_repair(held, held, cut, true, false) { return 0 }
	return cut
}

fn search_no_second_timer(through i64, now i64) int
	ensures
		result == 0
{
	fail := search_retryable(true, true, false, true, true, through, now)
	return search_retry_delay(false, fail, true, false)
}

fn search_retry_healthy_sibling(current i64) int
	requires
		current >= 7 && current <= 9007199254740991
	ensures
		result == 1000
{
	return search_retry_delay(true, search_retryable(true, true, false, true, true, 7, current), true, false)
}

fn search_timer_cannot_cross_reload(same bool, open bool, granted bool) bool
	requires
		!open || !same || !granted
	ensures
		!result
{
	return search_timer_fire(open, false, same, true) && search_retryable(true, granted, false, true, true, 0, 1)
}

fn search_tombstone_wins_after_retry(live bool, through i64) bool
	ensures
		!result
{
	return search_retryable(true, live, true, true, true, 0, through)
}

fn search_no_submission_after_clear(size int, provider bool) bool
	requires
		size <= 0 || size > 200 || !provider
	ensures
		!result
{
	return search_command_phase(size, provider, true) == 3
}

fn search_old_answer_dropped(ok bool, size int) int
	ensures
		result == 0
{
	return search_command_reply(true, false, true, ok, size)
}

fn search_access_removed_during_query(ok bool, count int) int
	ensures
		result == 4
{
	return search_command_reply(true, true, false, ok, count)
}
