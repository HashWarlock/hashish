module main

// Coalesce all intersections in a frame. Never advance from a hidden
// page, a detached observer, an earlier page or an uncommitted answer.
pub fn shown_answer(previous int, candidate int, reset int, newest int, visible bool, attached bool) int
	ensures
		result >= previous
		result == previous || result == candidate
		(result > previous) == (visible && attached && reset >= 0 && previous >= 0
			&& candidate > previous && candidate > reset && candidate <= newest)
		result == previous || (result > reset && result <= newest)
{
	if !visible || !attached || previous < 0 || reset < 0 { return previous }
	if candidate <= previous || candidate <= reset || candidate > newest { return previous }
	return candidate
}

// A view can see an answer before its connection is ready. The pending
// cursor stays local until the host confirms the current grants again.
pub fn dispatch_answer(shown int, read int, confirmed int, newest int, scope bool, ready bool, online bool, pending bool, refused bool) bool
	ensures
		result == (scope && ready && online && !pending && !refused && read >= 0
			&& confirmed >= 0 && shown > read && shown > confirmed && shown <= newest)
		!result || (scope && ready && online && shown > 0 && shown <= newest)
		!result || (!pending && !refused)
{
	if !scope || !ready || !online || pending || refused { return false }
	return read >= 0 && confirmed >= 0 && shown > read && shown > confirmed && shown <= newest
}

// A write can race a later answer or another reader tab. Accept only a
// receipt for this scope and at least this request, bounded by its snapshot.
pub fn answer_receipt(sent int, latest int, seen int, status int, scope bool) bool
	ensures
		result == (scope && sent > 0 && seen >= sent && seen <= latest && status >= 0 && status <= 3)
		!result || (latest >= sent && scope)
{
	return scope && sent > 0 && seen >= sent && seen <= latest && status >= 0 && status <= 3
}

// A redraw may reuse a grouped element for different entries. Of the
// first three visible rows, restore the first still holding its anchor.
pub fn retained_row(first bool, second bool, third bool) int
	ensures
		result >= -1 && result <= 2
		(result == 0) == first
		(result == 1) == (!first && second)
		(result == 2) == (!first && !second && third)
		(result == -1) == (!first && !second && !third)
{
	if first { return 0 }
	if second { return 1 }
	if third { return 2 }
	return -1
}

// After losing Read a page may retain just the active route in memory.
// 0 forget, 1 wait without fetching anything, 2 fetch a fresh snapshot.
// Navigation, loss of the product or a user switch cancels the route.
pub fn transcript_resume_route(same_viewer bool, product_visible bool, unchanged bool, can_read bool, listed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!same_viewer || !product_visible || !unchanged)
		(result == 1) == (same_viewer && product_visible && unchanged && (!can_read || !listed))
		(result == 2) == (same_viewer && product_visible && unchanged && can_read && listed)
{
	if !same_viewer || !product_visible || !unchanged { return 0 }
	if !can_read || !listed { return 1 }
	return 2
}
