module contracts

// A commit survives a process exit with no dispatch, or a provider
// accepting the first dispatch while its acknowledgement is lost.
pub fn redeliver_cancel(start i64, retry i64, acknowledged bool) (first i64, next i64, retired bool)
	requires
		start >= 1 && start <= 9007199254410991
		retry >= start && retry <= 9007199254440991
	ensures
		first == start + 30000
		(next > 0) == (retry >= first)
		next == 0 || next > first
		retired == (acknowledged && retry >= first)
{
	initial := delivery_fence(0, start)
	assert !delivery_ack(initial, initial, start, false)
	replacement := delivery_fence(initial, retry)
	assert !delivery_ack(replacement, initial, retry, true)
	return initial, replacement, delivery_ack(replacement, replacement, retry, acknowledged)
}

// An abort invalidates the inference lease before cleanup, even if the
// original poll tries to commit during the second cancellation attempt.
pub fn cancel_during_poll(approved bool, live bool, same_actor bool, same_policy bool,
	same_provider bool) (send bool, publish bool)
	ensures
		send == (approved && same_actor && same_policy && same_provider)
		!publish
{
	queued := queue_cancellation(true, approved, 'abort', '')
	sendable := cancellation_source(true, same_actor, same_policy, same_provider, true, true, queued)
	return sendable, durable_settle(same_actor, false, true, live)
}

// A different provider with the same model ID cannot receive an old job.
// Withdrawal during the interval between scan and claim also blocks it.
pub fn poll_after_reopen(offered bool, original bool, same_pin bool, current bool) (selected bool, dispatched bool)
	ensures
		selected == (offered && original && same_pin)
		dispatched == (offered && original && same_pin && current)
{
	visible := poll_route(true, offered && original, true, true, same_pin)
	return visible, visible && current
}
