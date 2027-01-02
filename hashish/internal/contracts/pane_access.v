module contracts

// The grouped layout reuses the dashboard's permission-checked tile IDs.
// It accepts only one named edit against a known revision.
pub fn pane_edit_allowed(known bool, visible bool, group bool, count int) bool
	ensures
		result == (known && visible && group && count >= 0 && count <= 48)
		!result || (known && visible && group)
		visible || !result
{
	if !known || !visible || !group { return false }
	return count >= 0 && count <= 48
}

// A projection may hide tabs after a grant changes. It must never make
// them disappear from a write to the original private tree.
pub fn pane_commit_allowed(current bool, retained bool, authorized bool, count int,
	bytes int) bool
	ensures
		result == (current && retained && authorized && count >= 0 && count <= 48
			&& bytes > 0 && bytes <= 65536)
		!result || (current && retained && authorized)
		!result || (count <= 48 && bytes <= 65536)
		retained || !result
{
	if !current || !retained || !authorized { return false }
	return count >= 0 && count <= 48 && bytes > 0 && bytes <= 65536
}

pub fn pane_tab_transition(before bool, after bool, visible bool) bool
	ensures
		result == (visible || before == after)
		!result || visible || !before || after
		!result || visible || !after || before
{
	if visible { return true }
	return before == after
}

// Initial tabs are authorized catalog IDs, never a client-supplied tree.
// Initialization cannot reset a saved, closed or fully hidden workspace.
pub fn pane_seed_allowed(revision i64, count int, unique bool, visible bool) bool
	ensures
		result == (revision == 0 && count > 0 && count <= 48 && unique && visible)
		!result || (unique && visible)
		revision == 0 || !result
{
	return revision == 0 && count > 0 && count <= 48 && unique && visible
}

// A tab insertion may activate an existing pane at the limit. A new tab
// requires a visible target and room in the original, unfiltered tree.
pub fn pane_append_allowed(count int, present bool, allowed bool, target bool) bool
	ensures
		result == (count >= 0 && count <= 48 && allowed && target && (present || count < 48))
		!result || (target && allowed)
		!result || present || count < 48
{
	if count < 0 || count > 48 || !target || !allowed { return false }
	return present || count < 48
}
