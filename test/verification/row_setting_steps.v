module contracts

fn app_reject_bad_lead(symbol int, tail int, size int) bool
	ensures
		symbol == 1 || !result
{
	return app_complete(size, app_transition(app_transition(0, symbol), tail))
}

fn app_reject_separator_end(state int, size int, symbol int) bool
	ensures
		(symbol != 3 && symbol != 4) || !result
{
	return app_complete(size, app_transition(state, symbol))
}

fn home_offer_after_choice(valid bool, signed bool, owner bool) bool
	ensures
		!result
{
	if home_choice(valid, false, signed, owner, false, false) != 2 { return false }
	return home_choice(true, true, false, false, true, true) == 2
}

fn row_editor_expires(then int, now int, opened i64, turn i64) bool
	ensures
		!result || ((then == 3 || then == 4) && (now == 3 || now == 4) && turn >= opened)
{
	if !workspace_open_edit(true, false, true, then) { return false }
	return setting_commit(opened, turn, true, workspace_open_edit(true, false, true, now), true)
}

fn mark_race(previous i64, newer i64, stale i64) bool
	ensures
		!result || (newer > previous && stale > newer)
{
	if mark_effect(true, true, true, true, newer < previous, newer == previous, false) != 3 {
		return false
	}
	return mark_effect(true, true, true, true, stale < newer, stale == newer, false) == 3
}

fn mark_replaced(permitted bool, valid bool, opened i64, turn i64, same bool) bool
	ensures
		!result || permitted && valid && same
{
	if mark_effect(permitted, true, valid, false, false, false, false) == 0 { return false }
	return setting_commit(opened, turn, true, true, same)
}

fn summary_next_read(prior int, next int, migrate bool, live bool) int
	ensures
		result != 2 || (live && migrate && next > prior)
		prior <= 0 || next >= prior || result == 0
{
	if !summary_registration(prior, next, true, migrate) { return 0 }
	return summary_read(live, prior, next, true, migrate)
}

fn summary_lost(form bool, changed bool, valid bool) bool
	ensures
		!result || (form && !changed && valid)
{
	return fact_update(true, true, true, form && !changed, valid)
}
