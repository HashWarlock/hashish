module contracts

// Only a literal, portable session component may reach the stop queue.
// The first character must be alphanumeric. The caller checks the bytes.
pub fn runner_directory(size int, first bool, rest bool, portable bool, directory bool) bool
	ensures
		result == (size > 0 && size <= 128 && first && rest && portable && directory)
		!result || (first && portable && directory)
		size > 0 || !result
{
	return size > 0 && size <= 128 && first && rest && portable && directory
}

// The host can decline new work during shutdown and caps outstanding
// requests, including cancelled operations that are still draining.
pub fn runner_storage_enter(active bool, authorized bool, cancelled bool, count int) bool
	ensures
		result == (active && authorized && !cancelled && count >= 0 && count < 64)
		!result || (!cancelled && authorized && active)
		!result || count + 1 <= 64
{
	return active && authorized && !cancelled && count >= 0 && count < 64
}

// Acquire the deletion right just before the irreversible step, after
// both the initial stop and the last queued worker have drained.
pub fn runner_delete_ready(allowed bool, stopped bool, drained bool, same bool, cancelled bool,
	begun bool) bool
	ensures
		result == (allowed && stopped && drained && same && !cancelled && !begun)
		!result || (allowed && same && stopped && drained)
		!cancelled || !result
		!begun || !result
{
	return allowed && stopped && drained && same && !cancelled && !begun
}

// 0 leaves a pending call, 1 waits for the real outcome, 2 abandons
// a read or a stop. Never report a committed deletion as cancelled.
pub fn runner_file_wait(cancelled bool, begun bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == !cancelled
		(result == 1) == (cancelled && begun)
		(result == 2) == (cancelled && !begun)
{
	if !cancelled { return 0 }
	if begun { return 1 }
	return 2
}
