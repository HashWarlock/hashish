module contracts

// A worker envelope accepted by the worker's own gate and projected by
// extensions/protocol.v. A context overflow sets both flags at the host.
// The host uses its own status set and retry budget even for valid envelopes.
pub fn host_schedule(status int, interrupted bool, limited bool, overflow bool, enabled bool,
	attempt int, limit int) bool
	ensures
		!result || (enabled && attempt > 0 && attempt <= limit && limit <= 8 && !limited && !overflow)
		result == (enabled && attempt >= 1 && attempt <= limit && limit <= 8 && !limited && !overflow
			&& ((interrupted && status == 0) || (!interrupted && (status == 429 || status == 500
				|| status == 502 || status == 503 || status == 504 || status == 520 || status == 524 || status == 525))))
{
	if !worker_failure_valid(status, interrupted, limited, overflow) { return false }
	action := model_failure(status, limited || overflow, interrupted, overflow)
	return retry_allowed(enabled, action == 2 || action == 3, attempt, limit)
}

// A recognized terminal diagnostic decoded by the worker. This is the
// diagnostic path only. Ordinary streams and transport failures are separate.
pub fn diagnostic_schedule(ready bool, status int, received int, expected int, pending bool,
	expired bool, size int, valid bool, limited bool, overflow bool, transient bool, enabled bool,
	attempt int, limit int) bool
	ensures
		result == (ready && status == 200 && received > 0 && received <= 65536 && !pending
			&& !expired && (expected == -1 || expected == received)
			&& size >= 1 && size <= 65536 && valid && !limited && !overflow && transient
			&& enabled && attempt >= 1 && attempt <= limit && limit <= 8)
{
	end := stream_end_action(ready, status, received, expected, pending, true, false, true, expired)
	if end != 1 || !stream_retry_allowed(size, valid, limited, overflow, transient) { return false }
	return host_schedule(0, true, false, false, enabled, attempt, limit)
}

// Prove the range once so the scheduling proof needs no multiplication.
pub fn approved_delay(factor int, base_ms int, cap_ms int) int
	requires
		factor >= 1 && factor <= 128 && base_ms >= 1 && base_ms <= 600000
		cap_ms >= 1 && cap_ms <= 600000
	ensures
		result > 0 && result <= cap_ms
{
	return retry_delay(factor, base_ms, cap_ms)
}

// Once a retry is approved, may an owner start from the resulting pending
// checkpoint? An unsafe timestamp always stops the write. A prior delayed
// poll cannot shorten the computed wait, even if the wall clock goes back.
pub fn retry_start(start i64, now i64, poll i64, owner bool, attempt int, limit int,
	base_ms int, cap_ms int) (allowed bool, deadline i64)
	requires
		attempt >= 1 && attempt <= limit && limit <= 8
		base_ms >= 1 && base_ms <= 600000 && cap_ms >= 1 && cap_ms <= 600000
		now >= 0 && now <= 9007199254740991 && poll >= 0 && poll <= 9007199254740991
	ensures
		deadline == 0 || (deadline > start && deadline <= 9007199254740991 && deadline <= start + cap_ms)
		allowed == (owner && deadline > 0 && now >= deadline)
		!allowed || now > start
		start < 1 || start > 9007199254740991 - cap_ms || deadline > 0
{
	delay := approved_delay(retry_factor(attempt), base_ms, cap_ms)
	at := retry_deadline(start, delay)
	if at <= 0 { return false, 0 }
	due := recovery_deadline(at, poll)
	return scheduled_claim('pending', owner, false, now, due) == 1, at
}

// A running generation's current lease and the recovery transaction must
// not both win at the same instant. Only the recovery action may run at expiry.
pub fn settle_or_recover(until i64, now i64, attempt int, owner bool) (settles bool, action int)
	requires
		now >= 0 && now <= 9007199254740991 && until > 0 && until <= 9007199254740991
		attempt >= 1 && attempt <= 9
	ensures
		settles == (now < until)
		(action == 2 && owner && !settles) || (action == 0 && (!owner || settles))
		!(settles && action == 2)
{
	fence := lease_state(true, attempt, true, until, now)
	return fence == 1, scheduled_claim('running', owner, fence == 2, now, 0)
}
