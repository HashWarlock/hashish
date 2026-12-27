module contracts

// Both sides of a slow keystore lookup are authorization boundaries.
// A missing slot must prevent even a UUID-only retry under this policy.
pub fn restore_provider_job(original bool, policy bool, present bool, api bool,
	model bool, current bool, expires i64, now i64, size int) bool
	ensures
		result == (original && policy && present && api && model && current
			&& now > 0 && now <= 9007199254740991
			&& (expires == 0 || (expires > now && expires <= 9007199254740991))
			&& size >= 1 && size < 4096)
		!result || (original && current && policy && present)
{
	route := poll_route(true, original, true, true, policy)
	handle := handle_route(true, present, true, api, model)
	allowed := handle_release(handle, route && current, expires, now)
	return handle_frame(allowed, size)
}

// A lost acknowledgement keeps the original job available for the
// authorized retry. A stale receipt cannot erase the replacement's slot.
pub fn retire_cancelled_job(start i64, ack_time i64, accepted bool, current bool) bool
	requires
		start >= 1 && start <= 9007199254410991
		ack_time >= start + 30000 && ack_time <= 9007199254740991
	ensures
		result == (accepted && current && ack_time < start + 330000)
{
	first := delivery_fence(0, start)
	assert !handle_retire(true, true, true, false)
	next := delivery_fence(first, first)
	assert first == start + 30000
	assert next == first + 300000
	if !current {
		stale := delivery_ack(next, first, ack_time, accepted)
		assert !stale
		return handle_retire(accepted, true, true, stale)
	}
	ack := delivery_ack(next, next, ack_time, accepted)
	assert ack == (accepted && ack_time < next)
	return handle_retire(accepted, true, true, ack)
}

// Even a valid response from a displaced lease must keep the current
// holder's private record intact.
pub fn replace_provider_job(owner bool, running bool, lease bool, live bool, named bool,
	staged bool) bool
	ensures
		result == (owner && running && lease && live && named && staged)
{
	won := durable_settle(owner, running, lease, live)
	replace := handle_transition(true, true, staged, named)
	return handle_retire(won, replace, false, false)
}
