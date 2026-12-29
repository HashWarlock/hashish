module contracts

fn hidden_tab_not_removed(current bool, authorized bool, bytes int) bool
	ensures
		!result
{
	kept := pane_tab_transition(true, false, false)
	return pane_commit_allowed(current, kept, authorized, 1, bytes)
}

fn hidden_tab_not_inserted(current bool, authorized bool, bytes int) bool
	ensures
		!result
{
	valid := pane_tab_transition(false, true, false)
	return pane_commit_allowed(current, true, authorized && valid, 1, bytes)
}

fn pane_authorized_step(expected i64, current i64, visible bool, group bool, count int) bool
	ensures
		!result || (expected == current && current >= 0 && current < 2147483647)
		!result || (visible && group && count >= 0 && count <= 48)
{
	next := dashboard_revision(expected, current)
	allowed := pane_edit_allowed(true, visible, group, count)
	return pane_commit_allowed(next > 0, true, allowed, count, 2048)
}
