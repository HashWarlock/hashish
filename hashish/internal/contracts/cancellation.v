module contracts

// Only an approved, already deferred job can need remote cleanup.
// A generation failure eligible for retry still owns its original job.
pub fn queue_cancellation(saved bool, enabled bool, action string, reason string) bool
	ensures
		result == (saved && enabled && (action == 'abort'
			|| (action == 'fail' && (reason == 'poll_limit' || reason == 'interrupted'))))
		!result || (saved && enabled)
{
	if !saved || !enabled { return false }
	return action == 'abort' || (action == 'fail' && (reason == 'poll_limit' || reason == 'interrupted'))
}

// The next eligible time doubles as a strictly increasing delivery fence.
// Allow 30 seconds to acknowledge a first dispatch, then space further
// deliveries by five minutes if the provider remains unavailable.
pub fn delivery_fence(previous i64, now i64) i64
	ensures
		(result > 0) == (previous >= 0 && now >= previous && now >= 1
			&& ((previous == 0 && now <= 9007199254710991)
			|| (previous > 0 && now <= 9007199254440991)))
		result == 0 || (result > previous && result > now && result <= 9007199254740991)
		result == 0 || (previous == 0 && result == now + 30000)
			|| (previous > 0 && result == now + 300000)
{
	if previous < 0 || now < previous || now < 1 { return 0 }
	if previous == 0 {
		if now > 9007199254710991 { return 0 }
		return now + 30000
	}
	if now > 9007199254440991 { return 0 }
	return now + 300000
}

// Only an acknowledgement for the live reservation retires an intent.
// Revision and recipient are matched by the owning SQLite transaction.
pub fn delivery_ack(current i64, claimed i64, now i64, accepted bool) bool
	ensures
		result == (accepted && current == claimed && now >= 1 && now < claimed
			&& claimed <= 9007199254740991)
		!result || (current > now && claimed == current)
{
	return accepted && current == claimed && now >= 1 && lease_window(claimed, now) == 1
}

// Check both sides of the immutable settlement before giving the worker
// its original private identity. The capability check is repeated at I/O.
pub fn cancellation_source(terminal bool, same_actor bool, same_policy bool, same_provider bool,
	same_task bool, deferred bool, enabled bool) bool
	ensures
		result == (terminal && same_actor && same_policy && same_provider && same_task && deferred && enabled)
{
	return terminal && same_actor && same_policy && same_provider && same_task && deferred && enabled
}
