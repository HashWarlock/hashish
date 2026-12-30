module contracts

fn owner_case_non_person(match_id bool, live bool, n int) bool
	ensures
		!result
{
	return panel_admit(false, match_id, live, n)
}

fn owner_case_other_person(n int) bool
	ensures
		!result
{
	return panel_admit(true, false, true, n)
}

fn owner_case_full(n int) bool
	requires
		n >= 256
	ensures
		!result
{
	return panel_admit(true, true, true, n)
}

fn owner_case_first(issued i64) bool
	requires
		issued > 0
	ensures
		result
{
	return panel_admit(true, true, panel_member(true, issued, issued, true), 0)
}

fn owner_case_grant_change(a i64, b i64) bool
	requires
		a != b
	ensures
		!result
{
	return panel_member(true, a, b, true)
}

fn owner_case_released(issued i64) bool
	ensures
		!result
{
	return panel_member(true, issued, issued, false)
}

fn owner_case_cold_window(size int) int
	ensures
		result == 200
{
	return panel_window(size, false, true)
}

fn owner_case_shared_window(size int) int
	requires
		size >= 200 && size <= 1024
	ensures
		result >= size && result <= 1024
{
	return panel_window(panel_window(size, true, true), true, false)
}

fn owner_case_complete_window(size int) int
	requires
		size >= 624 && size <= 1024
	ensures
		result == 1024
{
	return panel_window(panel_window(size, true, true), true, true)
}

fn owner_case_unwatched(core bool, a bool, b bool) int
	ensures
		result == 0
{
	return panel_observers(false, core, a, b)
}

fn owner_case_attached(core bool) int
	ensures
		result > 0
{
	return panel_observers(true, core, true, false)
}

fn owner_case_equal(watch bool) bool
	ensures
		!result
{
	return panel_emit(true, watch, true, true)
}

fn owner_case_reattach(same bool) bool
	ensures
		result
{
	return panel_emit(true, true, false, same)
}

fn owner_case_hidden(live bool, seen bool, same bool) bool
	ensures
		!result
{
	return panel_emit(live, false, seen, same)
}

fn owner_case_unlisted(ok bool, topic bool, exists bool) bool
	ensures
		!result
{
	return panel_document(ok, false, true, topic, exists)
}

fn owner_case_no_topic(listed bool) bool
	ensures
		!result
{
	return panel_document(true, listed, true, true, false)
}

fn owner_case_long_name(exists bool) bool
	ensures
		!result
{
	return panel_document(true, true, false, true, exists)
}

fn owner_case_plain_file(live bool) bool
	ensures
		result == live
{
	return panel_document(live, true, true, false, false)
}

fn owner_case_stale_batch(before int, now int, n int, extra int) bool
	requires
		before != now
	ensures
		!result
{
	return panel_switch(true, before, now, n, 0, extra, true)
}

fn owner_case_blocked_batch(rev int, n int, refused int, extra int) bool
	requires
		refused > 0
	ensures
		!result
{
	return panel_switch(true, rev, rev, n, refused, extra, true)
}

fn owner_case_whole_batch(rev int, n int) bool
	requires
		rev >= 0 && rev < 2147483647 && n >= 1 && n <= 256
	ensures
		result
{
	return panel_switch(true, rev, rev, n, 0, 0, false)
}

fn owner_case_dependency(rev int, n int, more int) bool
	requires
		more > 0
	ensures
		!result
{
	return panel_switch(true, rev, rev, n, 0, more, false)
}

fn owner_case_only(rev int, more int) bool
	requires
		rev >= 0 && rev < 2147483647 && more > 0
	ensures
		result
{
	return panel_switch(true, rev, rev, 1, 0, more, true)
}

fn owner_case_revoked_write(issued i64, current i64, rev int) bool
	requires
		issued != current
	ensures
		!result
{
	return panel_switch(panel_member(true, issued, current, true), rev, rev, 1, 0, 0, false)
}

fn owner_case_wrong_record(old int, reply int, actual int) bool
	requires
		reply != actual
	ensures
		!result
{
	return panel_record(true, old, reply, actual)
}

fn owner_case_reused_record(last int) bool
	ensures
		!result
{
	return panel_record(true, last, last, last)
}

fn owner_case_unobserved(last int, next int) bool
	ensures
		!result
{
	return panel_record(false, last, next, next)
}

fn owner_case_no_supervisor(ready bool) bool
	ensures
		!result
{
	return panel_prepare(true, false, ready, 0, false)
}

fn owner_case_unsafe_start(n int) bool
	requires
		n > 0
	ensures
		!result
{
	return panel_prepare(true, true, true, n, false)
}

fn owner_case_scheduled(available bool) bool
	ensures
		!result
{
	return panel_prepare(true, true, available, 0, true)
}

fn owner_case_no_answer(id i64, ticket i64) bool
	ensures
		!result
{
	return panel_restart(true, id, id, ticket, ticket, false)
}

fn owner_case_moved_handle(id i64, other i64, ticket i64) bool
	requires
		id != other
	ensures
		!result
{
	return panel_restart(true, id, other, ticket, ticket, true)
}

fn owner_case_different_reply(id i64, a i64, b i64) bool
	requires
		a != b
	ensures
		!result
{
	return panel_restart(true, id, id, a, b, true)
}

fn owner_case_once(id i64, ticket i64) bool
	ensures
		!result
{
	return panel_restart(true, id, id, ticket, 0, true)
}

fn owner_case_late_revoke(id i64, ticket i64, a i64, b i64) bool
	requires
		a != b
	ensures
		!result
{
	return panel_restart(panel_member(true, a, b, true), id, id, ticket, ticket, true)
}

fn owner_case_after_reply(id i64, ticket i64, gen i64) bool
	requires
		id > 0 && ticket > 0 && gen > 0
	ensures
		result
{
	return panel_restart(panel_prepare(panel_member(true, gen, gen, true), true, true, 0, false), id, id, ticket, ticket, true)
}
