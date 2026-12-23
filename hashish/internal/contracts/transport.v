module contracts

// Bound queued frame counts and bytes independently. Zero-length messages
// consume a slot. Never add an attacker-controlled length before checking it.
pub fn link_queue_room(count int, used int, size int) bool
	ensures
		result == (count >= 0 && count < 65536 && used >= 0 && used <= 8388608
			&& size >= 0 && size <= 4194304 && size <= 8388608 - used)
		!result || (count + 1 <= 65536 && used + size <= 8388608)
{
	if count < 0 || count >= 65536 || used < 0 || used > 8388608 { return false }
	return size >= 0 && size <= 4194304 && size <= 8388608 - used
}

// Only the first termination may notify the owner. A process exit may
// already account for a close. Zero means no notification in that case.
pub fn link_notice(closed bool, local bool, silent bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (closed || silent)
		(result == 1) == (!closed && !silent && local)
		(result == 2) == (!closed && !silent && !local)
{
	if closed || silent { return 0 }
	return if local { 1 } else { 2 }
}
