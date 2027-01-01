module contracts

// Older measurements inside a retained interval cannot become baselines.
// The last request is independent of what the current head kept.
fn figure_compaction_step(measure i64, prompt i64, ignored bool) bool
	ensures
		result
{
	head := figure_entry(false, false, true, true)
	retained := figure_entry(false, head == 2, true, false)
	older := figure_entry(false, retained == 3, true, true)
	outside := figure_entry(false, older == 4, false, false)
	message := figure_message(true, ignored, retained == 3, measure)
	return head == 2 && retained == 3 && older == 4 && outside == 0
		&& message != 2 && (message == 0) == ignored
		&& figure_latest(false, true, prompt) == (prompt > 0)
		&& figure_known(true, false, head == 2)
}

fn figure_incomplete_page(measure i64, ignored bool) bool
	ensures
		result
{
	action := figure_message(true, ignored, false, measure)
	found := figure_known(true, action == 2, false)
	return found == (!ignored && measure > 0)
		&& figure_pressure(-1, measure) == 0
		&& !figure_latest(true, true, measure)
}

fn figure_unsafe_prompt(input i64, read i64, written i64) bool
	ensures
		result
{
	partial := figure_sum(input, read)
	full := figure_sum(partial, written)
	return (partial >= 0 || full == -1) && (full < 0 || (full >= input && full >= read && full >= written))
		&& !figure_latest(false, true, -1)
}

fn figure_commit_then_revoke(rev i64, later i64, ready bool) bool
	requires
		rev >= 0
		later >= rev
	ensures
		result
{
	initial := figure_frame(false, true, true, false, 0, rev)
	delta := figure_frame(false, true, true, initial == 1, rev, rev)
	clear := figure_frame(false, true, false, initial == 1, rev, later)
	revoke := figure_frame(false, false, ready, false, later, rev)
	return initial == 1 && delta == 0 && clear == 2 && revoke == -1
		&& figure_frame(revoke == -1, true, true, false, later, later) == 0
}

fn figure_stale_frame(latest i64, earlier i64, visible bool, ready bool) bool
	requires
		latest > earlier
		earlier >= 0
	ensures
		result
{
	return figure_frame(false, true, ready, visible, latest, earlier) == 0
		&& figure_frame(false, false, ready, visible, latest, earlier) == -1
}

fn figure_pressure_boundaries() bool
	ensures
		result
{
	return figure_pressure(7999, 10000) == 0 && figure_pressure(8000, 10000) == 1
		&& figure_pressure(9499, 10000) == 1 && figure_pressure(9500, 10000) == 2
		&& figure_pressure(9500, 0) == 0
}
