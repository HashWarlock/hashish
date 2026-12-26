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

// Apply the same send policy to connecting sockets and sandbox relays.
// 0 ignores a late callback, 1 closes the link, 2 queues, 3 sends now.
pub fn link_send(stopped bool, connecting bool, count int, used int, size int) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == stopped
		(result == 2) == (!stopped && connecting && count >= 0 && count < 65536
			&& used >= 0 && used <= 8388608 && size >= 0 && size <= 4194304 && used + size <= 8388608)
		(result == 3) == (!stopped && !connecting && size >= 0 && size <= 4194304)
		result != 2 || (count + 1 <= 65536 && used + size <= 8388608)
{
	if stopped { return 0 }
	if connecting {
		if link_queue_room(count, used, size) { return 2 }
		return 1
	}
	if size < 0 || size > 4194304 { return 1 }
	return 3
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

// The byte before a tail window and the preceding newline can affect
// its first line. Discard an older chunk only when the remaining suffix
// has room for that lookbehind. A maximum integer limit must not wrap.
pub fn drop_output_chunk(bytes int, lines int, byte_limit int, line_limit int) bool
	ensures
		result == (bytes >= 0 && lines >= 0 && byte_limit >= 0 && line_limit >= 0
			&& ((bytes > 0 && bytes - 1 > byte_limit) || (lines > 0 && lines - 1 > line_limit)))
		!result || bytes > byte_limit || lines > line_limit
		!result || (bytes > 1 || lines > 1)
{
	if bytes < 0 || lines < 0 || byte_limit < 0 || line_limit < 0 { return false }
	return (bytes > 1 && bytes - 1 > byte_limit) || (lines > 1 && lines - 1 > line_limit)
}
