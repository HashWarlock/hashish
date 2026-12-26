module contracts

// These queues hold sends before hello or receives during a handler.
// Count live frames only. A byte quota never replaces the frame quota.
pub fn channel_room(count int, used int, size int, frames int, bytes int) bool
	ensures
		result == (frames >= 1 && frames <= 131072 && bytes >= 1 && bytes <= 8388608
			&& count >= 0 && count < frames && used >= 0 && used <= bytes
			&& size >= 0 && size <= 4194304 && size <= bytes - used)
		!result || (count + 1 <= frames && used + size <= bytes)
{
	if frames < 1 || frames > 131072 || bytes < 1 || bytes > 8388608 { return false }
	if count < 0 || count >= frames || used < 0 || used > bytes { return false }
	return size >= 0 && size <= 4194304 && size <= bytes - used
}

// The last receipt can be newer than the last tick. Subtracting a
// reported pause can then make elapsed negative. A pause preserves at
// least one ping interval of silence, without wrapping the clock.
pub fn channel_silence(prior i64, elapsed i64, paused bool, ping i64) i64
	requires
		prior >= 0 && ping > 0 && (paused || elapsed >= 0)
	ensures
		result >= 0 && (!paused || result >= ping)
		elapsed <= 9223372036854775807 - prior || result == 9223372036854775807
		elapsed > 9223372036854775807 - prior || (paused && prior + elapsed < ping && result == ping)
			|| ((!paused || prior + elapsed >= ping) && result == prior + elapsed)
{
	if elapsed > max_i64 - prior { return max_i64 }
	total := prior + elapsed
	if paused && total < ping { return ping }
	return total
}

// 0 waits, 1 sends the first heartbeat, 2 closes even during greeting.
pub fn channel_heartbeat(open bool, pinged bool, silent i64, ping i64, timeout i64) int
	requires
		silent >= 0 && ping > 0 && timeout > ping
	ensures
		result >= 0 && result <= 2
		(result == 2) == (silent >= timeout)
		(result == 1) == (open && !pinged && silent >= ping && silent < timeout)
{
	if silent >= timeout { return 2 }
	if !open || pinged || silent < ping { return 0 }
	return 1
}

// Count a pong only against pings already sent on its arrival. A held
// pong cannot release a fence created while the handler was running.
pub fn channel_pong(prior u64, sent_at_arrival u64, fence u64) (credited u64, release bool)
	ensures
		credited >= prior
		(credited == prior) == (prior >= sent_at_arrival)
		prior >= sent_at_arrival || (credited == prior + 1 && credited <= sent_at_arrival)
		release == (credited > prior && credited == fence)
		!release || (fence != 0 && fence <= sent_at_arrival)
{
	if prior >= sent_at_arrival { return prior, false }
	next := prior + 1
	return next, next == fence
}
