module contracts

fn tab_reopen_step(current int, expected int, count int, visible bool, same bool) int
	ensures
		result == 0 || result == 2 || (current == 0 && expected == 0 && visible)
		result != 1 || (count > 0 && count <= 48 && same)
{
	next := dashboard_revision(i64(expected), i64(current))
	allowed := pane_seed_allowed(i64(current), count, true, visible)
	return tab_reply(true, same, allowed, true, expected, int(next))
}

fn tab_hidden_insert_step(count int, visible bool, target bool, retained bool) bool
	ensures
		!result || (count >= 0 && count < 48 && visible && target && retained)
{
	ok := pane_append_allowed(count, false, visible, target)
	if !ok { return false }
	return pane_commit_allowed(true, retained, ok, count + 1, 1024)
}

fn tab_lost_reply_step(expected int, stored int, live bool) int
	ensures
		result == 0 || (result == 2 && live)
{
	return tab_reply(live, true, false, true, expected, stored)
}

fn tab_stale_reply_step(expected int, received int, write bool) int
	ensures
		result == 0
{
	return tab_reply(true, false, true, write, expected, received)
}

fn tab_chord_step(key int, armed bool, blocked bool, at int, count int) int
	ensures
		result < 0 || (armed && !blocked && result < count && result != at)
		result < 0 || (at >= 0 && count <= 48)
{
	action := tab_key(key, armed, false, false, false, blocked)
	return tab_target(action, at, count)
}
