module contracts

// The host keeps one durable delivery per commit. Attempts begin only
// with a live contributor. Five interrupted callbacks require new code
// in this incarnation, or a fresh process.
pub fn removal_offer(busy bool, running bool, crashes int, ready bool, hooks bool,
	blocked bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (busy || crashes < 0 || crashes > 4 || !ready || blocked)
		(result == 1) == (!busy && ready && !blocked && running && crashes == 4)
		result != 2 || (hooks && !busy && ready && !blocked && crashes >= 0 && crashes <= 4)
		result != 3 || (!hooks && !busy && ready && !blocked)
{
	if busy || crashes < 0 || crashes > 4 || !ready || blocked { return 0 }
	if running && crashes == 4 { return 1 }
	return if hooks { 2 } else { 3 }
}

// Successful work alone can remove the row. Cancellation, a stale
// reservation or lost authority never acknowledges a delivery.
pub fn removal_outcome(live bool, owns bool, approved bool, failed bool, finished bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (live && owns && approved && finished && !failed)
		(result == 2) == (live && owns && approved && failed)
		!owns || live || result == 0
{
	if !live || !owns || !approved { return 0 }
	if failed { return 2 }
	return if finished { 1 } else { 0 }
}
