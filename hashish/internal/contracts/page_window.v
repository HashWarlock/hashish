module contracts

// Pointer capture in a test window. A terminal event is applied only after
// dispatch, even if a listener transferred the pointer or stopped bubbling.
// Keep = 0, assign = 1, release = 2.
pub fn page_pointer_change(open bool, terminal bool, take bool, owner bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (open && !terminal && take)
		(result == 2) == (open && (terminal || (!take && owner)))
		(result == 0) == (!open || (!terminal && !take && !owner))
{
	if !open { return 0 }
	if terminal { return 2 }
	if take { return 1 }
	return if owner { 2 } else { 0 }
}

// Select a registration before allocating its signal bridge. Preserve the
// first callback of a duplicate, including its once and signal options.
pub fn page_listener_action(open bool, valid bool, aborted bool, duplicate bool, count int) int
	ensures
		(result == 1) == (open && valid && !aborted && !duplicate && count >= 0 && count < 1024)
		(result == 0) == (open && valid && (aborted || duplicate))
		(result == 2) == (!open || !valid || (!aborted && !duplicate && (count < 0 || count >= 1024)))
		result >= 0 && result <= 2
{
	if !open || !valid { return 2 }
	if aborted || duplicate { return 0 }
	return if count >= 0 && count < 1024 { 1 } else { 2 }
}
