module contracts

// If the SDK accepts a nonzero delay, the host accepts that same status
// and duration. Neither adapter can use a header to unblock a veto.
pub fn hint_crosses_pipe(status int, ms int, interrupted bool, limited bool, overflow bool) bool
	ensures
		result == (ms >= 1 && ms <= 60000 && !interrupted && !limited && !overflow
			&& (status == 429 || status == 500 || status == 502 || status == 503
				|| status == 504 || status == 520 || status == 524 || status == 525))
{
	if ms == 0 || !worker_failure_valid(status, interrupted, limited, overflow)
		|| !worker_hint_valid(status, interrupted, limited, overflow, ms) { return false }
	return retry_hint_valid(status, ms) && model_failure(status, limited || overflow, interrupted, overflow) == 2
}

// The only canonical records are an unchanged schedule with no extra
// field, or a strictly longer delay that still fits both budgets.
fn reopened_delay(backoff int, cap_ms int, elapsed i64) int
	requires
		backoff > 0 && backoff <= cap_ms && cap_ms <= 600000
		elapsed >= backoff && elapsed <= cap_ms && (elapsed == backoff || elapsed <= 60000)
	ensures
		result == elapsed
{
	if elapsed > backoff { return retry_checkpoint_delay(backoff, cap_ms, elapsed, true, true) }
	return retry_checkpoint_delay(backoff, cap_ms, 0, false, true)
}

// Recomputing the deadline from a valid start and the recovered delay
// must produce the exact saved timestamp, even at the last safe millisecond.
fn replay_deadline(start i64, deadline i64, delay int) i64
	requires
		delay >= 1 && delay <= 600000
		start >= 1 && start <= 9007199254740991 - delay
		deadline == start + delay
	ensures
		result == deadline
{
	return retry_deadline(start, delay)
}

// An eligible transient worker can extend only within both ceilings.
// Save the normalized delay only when it changes the owner's schedule.
// The exact stored deadline must be recoverable, or scheduling must fail.
pub fn checkpoint_roundtrip(backoff int, cap_ms int, hint int, start i64) (saved i64, recovered i64)
	requires
		backoff > 0 && backoff <= cap_ms && cap_ms <= 600000
	ensures
		saved == recovered
		saved == 0 || (saved > start && saved <= 9007199254740991 && saved - start >= backoff
			&& saved - start >= hint && saved - start <= cap_ms)
		(hint >= 0 && hint <= cap_ms && hint <= 60000) || saved == 0
		start < 1 || start > 9007199254740991 - cap_ms || hint < 0 || hint > cap_ms
			|| hint > 60000 || saved > start
{
	ms := provider_wait(backoff, cap_ms, hint)
	deadline := retry_deadline(start, ms)
	if deadline == 0 { return 0, 0 }
	elapsed := deadline - start
	assert elapsed == ms
	checked := reopened_delay(backoff, cap_ms, elapsed)
	assert checked == ms
	return deadline, replay_deadline(start, deadline, checked)
}
