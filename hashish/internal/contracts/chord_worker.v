module contracts

// Monotonic milliseconds from a process-local origin. Negative timestamps
// are sentinels. Subtract only after checking the inputs to prevent overflow.
pub fn worker_idle(running bool, idle_since_ms i64, now_ms i64, idle_ms int) bool
	ensures
		result == (running && idle_ms >= 0 && idle_since_ms >= 0 && now_ms >= idle_since_ms
			&& now_ms - idle_since_ms >= idle_ms)
{
	if !running || idle_ms < 0 || idle_since_ms < 0 || now_ms < idle_since_ms { return false }
	return now_ms - idle_since_ms >= idle_ms
}

pub fn worker_recover(running bool, lost bool, last_recovery_ms i64, now_ms i64) bool
	ensures
		result == (running && lost && now_ms >= 0 && (last_recovery_ms == -1 ||
			(last_recovery_ms >= 0 && now_ms >= last_recovery_ms && now_ms - last_recovery_ms >= 60000)))
{
	if !running || !lost || now_ms < 0 { return false }
	if last_recovery_ms == -1 { return true }
	if last_recovery_ms < 0 || last_recovery_ms > now_ms { return false }
	return now_ms - last_recovery_ms >= 60000
}

// A managed Vroom accepts a whole number of seconds. Keep conversion to
// milliseconds within the signed 32-bit range on every platform.
pub fn worker_idle_seconds(seconds int) bool
	ensures
		result == (seconds >= 1 && seconds <= 86400)
{
	return seconds > 0 && seconds <= 86400
}
