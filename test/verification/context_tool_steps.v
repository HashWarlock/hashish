module contracts

fn context_full_neighbors() int
	ensures
		result == 220
{
	return history_read_capacity(1, 20, 5, 20, 10)
}

fn context_omission_wins(first i64, later i64) i64
	requires
		first > 0
		later > first
		later <= 9007199254740991
	ensures
		result == first
		result < later
{
	return history_next_entry(true, first, later)
}

fn context_tail_no_cursor(first i64, later i64) i64
	ensures
		result == 0
{
	return history_next_entry(false, first, later)
}

fn context_no_earlier_entries(inherited i64) i64
	requires
		inherited >= 0
		inherited < 9007199254740991
	ensures
		result == -1
{
	return history_exclusive_end(inherited + 1, inherited)
}

fn context_no_foreign_match(target i64, source i64, id i64) bool
	requires
		target != source
	ensures
		!result
{
	return history_search_hit(true, target, source, id, 0, 0)
}

fn context_handoff_script(requested bool, units int) bool
	ensures
		!result
{
	return history_handoff(true, requested, false, true, units)
}

fn context_hidden_guidance(code_mode bool, search bool) bool
	ensures
		!result
{
	return history_guidance(code_mode, search, false)
}

fn context_limit_lost_edit(saved int, proposed int) int
	requires
		saved >= 1
		saved <= 20
	ensures
		result == saved
{
	next := history_pick(false, true, true, proposed, false, true)
	return history_search_limit(saved, next == 3, proposed)
}

fn context_limit_refused_retry(saved int, proposed int) int
	requires
		saved >= 1
		saved <= 20
		proposed >= 1
		proposed <= 20
	ensures
		result == proposed
{
	first := history_pick(true, true, true, proposed, false, false)
	still := history_search_limit(saved, first == 3, proposed)
	retry := history_pick(true, true, true, proposed, false, true)
	return history_search_limit(still, retry == 3, proposed)
}

fn context_limit_stale_answer(value int, waiting bool) int
	ensures
		result == 0
{
	return history_pick(true, true, false, value, waiting, true)
}
