module contracts

// Local Changes-pane route. An absent segment means the current conversation.
// 0 refuses malformed segments, 1 selects the current conversation, 2 selects a key.
pub fn pane_route(present bool, size int, first_nonzero bool, decimal bool) int
	ensures
		(result == 1) == !present
		(result == 2) == (present && size > 0 && size <= 20 && first_nonzero && decimal)
		result >= 0 && result <= 2
{
	if !present { return 1 }
	if size <= 0 || size > 20 || !first_nonzero || !decimal { return 0 }
	return 2
}

// A released permit is passed to the oldest waiter without a free slot
// appearing between the two loads. Reject impossible snapshots.
pub fn pane_take(limit int, active int, waiting int, cancelled bool) int
	ensures
		(result == 1) == (!cancelled && limit > 0 && limit <= 64 && active >= 0 && active < limit && waiting == 0)
		(result == 2) == (!cancelled && limit > 0 && limit <= 64 && active == limit && waiting >= 0 && waiting < 3000)
		result >= 0 && result <= 2
		cancelled == false || result == 0
{
	if cancelled || limit < 1 || limit > 64 || active < 0 || active > limit { return 0 }
	if active < limit { return if waiting == 0 { 1 } else { 0 } }
	if waiting < 0 || waiting >= 3000 { return 0 }
	return 2
}

pub fn pane_release(active int, waiting int) int
	ensures
		(result == -1) == (active <= 0 || active > 64 || waiting < 0 || waiting > 3000)
		result == -1 || waiting != 0 || result == active - 1
		result == -1 || waiting == 0 || result == active
		result >= -1 && result <= 64
{
	if active <= 0 || active > 64 || waiting < 0 || waiting > 3000 { return -1 }
	if waiting > 0 { return active }
	return active - 1
}

// If cancellation loses a race to the wakeup it already owns the slot.
// 1 removes the waiting entry. 2 releases an assigned slot.
pub fn pane_cancel(queued bool, granted bool) int
	ensures
		(result == 1) == (queued && !granted)
		(result == 2) == (!queued && granted)
		(result == 0) == (queued == granted)
{
	if queued == granted { return 0 }
	return if queued { 1 } else { 2 }
}

pub fn pane_compare(left int, right int) bool
	ensures
		result == (left >= 0 && left <= 400 && right >= 0 && right <= 400)
{
	return left >= 0 && left <= 400 && right >= 0 && right <= 400
}

// UTF-16 offsets, as on a Chord surface. Bound input before multiplying.
pub fn pane_mark(overlap int, longest int) bool
	ensures
		result == (longest >= 0 && longest <= 4194304 && overlap >= 0 && overlap <= longest && overlap * 3 >= longest)
{
	if overlap < 0 || overlap > longest || longest > 4194304 { return false }
	return overlap * 3 >= longest
}

// Merge adjacent changes, including separated changes when only whitespace
// was preserved between them. A retained word splits the ranges.
pub fn pane_join(marked bool, previous bool, adjacent bool, gap bool) bool
	ensures
		result == (marked && previous && (adjacent || gap))
{
	return marked && previous && (adjacent || gap)
}

pub fn pane_count(current int, added int) int
	ensures
		(result == -1) == (current < 0 || added <= 0 || added > 2147483647 - current)
		result == -1 || (result == current + added && result > current)
{
	if current < 0 || added <= 0 || added > 2147483647 - current { return -1 }
	return current + added
}
