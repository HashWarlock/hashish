module contracts

// A finished slot and a later script result may describe the same call.
// Only a successful, newly observed call can trigger a delivery.
pub fn arrival_once_step(first bool, wanted bool, failed bool, seen bool) bool
	ensures
		result
{
	slot := arrival_nested(true, wanted, first, seen, true, failed)
	told := seen || slot >= 2
	listed := arrival_listed(true, true, wanted, told, true)
	repeated := arrival_nested(true, wanted, false, told, true, false)
	return !listed && repeated == 0 && (slot != 3 || (!failed && !first && !seen && wanted))
}

// An old tail stays old when the cursor advances. Dropping a slot
// prevents an otherwise valid result from delivering anything.
pub fn arrival_replay_step(before i64, id i64, next i64, running bool) bool
	ensures
		result
{
	if !arrival_fresh(before, id) || !arrival_fresh(id, next) { return true }
	gone := arrival_watch(running, false, false)
	return !arrival_fresh(next, id) && !arrival_fresh(next, next)
		&& !arrival_listed(gone, true, true, false, true)
}
