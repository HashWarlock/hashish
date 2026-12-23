module contracts

// A new conversation starts at revision zero. An archived conversation
// can only be restored. Do not strand work when archiving or resetting.
pub fn durable_transition(action string, revision int, archived bool, busy bool) bool
	ensures
		result == ((revision == 0 && (action == 'create' || action == 'fork'))
			|| (revision > 0 && archived && action == 'restore')
			|| (revision > 0 && !archived && ((!busy && (action == 'reset' || action == 'archive'))
				|| action == 'message' || action == 'rename' || action == 'pin' || action == 'unpin'
				|| action == 'submit' || action == 'abort')))
{
	if revision == 0 { return action == 'create' || action == 'fork' }
	if revision < 0 { return false }
	if archived { return action == 'restore' }
	if action == 'reset' || action == 'archive' { return !busy }
	return action == 'message' || action == 'rename' || action == 'pin' || action == 'unpin'
		|| action == 'submit' || action == 'abort'
}

// Return 0 to deny, 1 to start an attempt, 2 to durably mark an interrupted
// task failed, or 3 to return its existing outcome without another invocation.
pub fn durable_claim(status string, owner bool, expired bool, attempts int) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (owner && attempts >= 0 && attempts < 3
			&& (status == 'pending' || (status == 'running' && expired)))
		(result == 2) == (owner && attempts >= 3
			&& (status == 'pending' || (status == 'running' && expired)))
		(result == 3) == (owner && (status == 'completed' || status == 'failed' || status == 'aborted'))
{
	if !owner { return 0 }
	if status == 'completed' || status == 'failed' || status == 'aborted' { return 3 }
	if attempts < 0 || (status != 'pending' && !(status == 'running' && expired)) { return 0 }
	if attempts >= 3 { return 2 }
	return 1
}

// Stale workers cannot publish into a new attempt even if the user is the same.
pub fn durable_settle(owner bool, running bool, matching_lease bool, before_deadline bool) bool
	ensures
		result == (owner && running && matching_lease && before_deadline)
{
	return owner && running && matching_lease && before_deadline
}

pub fn durable_retry(retryable bool, attempts int) bool
	ensures
		result == (retryable && attempts > 0 && attempts < 3)
{
	return retryable && attempts >= 1 && attempts <= 2
}
