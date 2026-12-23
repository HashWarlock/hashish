module contracts

// Dashboard requests target the authenticated launcher portfolio only.
pub fn dashboard_route(tool string, fields int, object bool) bool
	ensures
		result == ((tool == 'dashboard.read' || tool == 'dashboard.save') && fields == 2 && object)
{
	return object && fields == 2 && (tool == 'dashboard.read' || tool == 'dashboard.save')
}

pub fn dashboard_metric(kind string, cases bool, rooms bool) bool
	ensures
		result == ((kind == 'cases' && cases) || (kind == 'rooms' && rooms)
			|| kind == 'components' || kind == 'connectors' || kind == 'standards'
			|| kind == 'agents' || kind == 'skills' || kind == 'tools')
{
	if kind == 'cases' { return cases }
	if kind == 'rooms' { return rooms }
	return kind == 'components' || kind == 'connectors' || kind == 'standards'
		|| kind == 'agents' || kind == 'skills' || kind == 'tools'
}

pub fn dashboard_settings(fields int, theme string, count int) bool
	ensures
		result == (fields == 3 && count > 0 && count <= 48
			&& (theme == 'paper' || theme == 'midnight' || theme == 'grove'
				|| theme == 'system' || theme == 'system-grove'))
{
	if fields != 3 || count < 1 || count > 48 { return false }
	return theme == 'paper' || theme == 'midnight' || theme == 'grove'
		|| theme == 'system' || theme == 'system-grove'
}

// Invisible tiles are suppressed on read and prohibited on save.
pub fn dashboard_tile(fields int, size string, duplicate bool, visible bool, saving bool, pane bool) (valid bool, include bool)
	ensures
		valid == (((!pane && fields == 2) || (pane && fields == 3)) && !duplicate && (visible || !saving)
			&& (size == 'small' || size == 'wide' || size == 'large'))
		include == (valid && visible)
{
	if duplicate || (saving && !visible) { return false, false }
	if (pane && fields != 3) || (!pane && fields != 2) { return false, false }
	ok := size == 'small' || size == 'wide' || size == 'large'
	return ok, ok && visible
}

// A single pane occupies the root. Each split adds exactly four bytes.
pub fn dashboard_pane(length int) bool
	ensures
		result == (length >= 0 && length <= 48 && length % 4 == 0)
{
	if length < 0 || length > 48 { return false }
	return length % 4 == 0
}

pub fn dashboard_branch(axis string, percent int, side string) bool
	ensures
		result == ((axis == 'x' || axis == 'y') && (side == 'a' || side == 'b')
			&& percent >= 10 && percent <= 90 && percent % 5 == 0)
{
	if axis != 'x' && axis != 'y' { return false }
	if percent < 10 || percent > 90 || percent % 5 != 0 { return false }
	return side == 'a' || side == 'b'
}

// Both branches must exist in storage. Hide the divider whenever only one
// child has a visible descendant, without revealing the hidden branch.
pub fn dashboard_siblings(left bool, right bool, visible_left bool, visible_right bool) (valid bool, keep bool)
	ensures
		valid == (left && right)
		keep == (valid && visible_left && visible_right)
{
	if !left || !right { return false, false }
	return true, visible_left && visible_right
}

// Revision zero represents an absent row. Reject stale and exhausted writes.
pub fn dashboard_revision(expected i64, current i64) i64
	ensures
		(result == -1) == (expected != current || current < 0 || current >= 2147483647)
		result == -1 || (result == current + 1 && result > 0 && result <= 2147483647)
{
	if expected != current || current < 0 || current >= 2147483647 { return -1 }
	return current + 1
}
