module contracts

// A policy refusal carries its layer separately. Codes 1..4 are invalid,
// blocked, listed-only and locked. A lock being applied is already active.
pub fn creation_policy(invalid bool, blocked bool, listed bool, locked bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!invalid && !blocked && !listed && !locked)
		(result == 1) == invalid
		(result == 2) == (!invalid && blocked)
		(result == 3) == (!invalid && !blocked && listed)
		(result == 4) == (!invalid && !blocked && !listed && locked)
{
	if invalid { return 1 }
	if blocked { return 2 }
	if listed { return 3 }
	if locked { return 4 }
	return 0
}

// Audience 1 all, 2 people, 3 agents. Zero denotes no public maker.
// Do not reveal occupancy or the caller's role in a less privileged refusal.
pub fn creation_refusal(policy int, audience int, worker bool, rank int, needs int, agent_tick bool,
	workspace bool, below bool, children bool, single bool, occupied bool) int
	ensures
		result >= 0 && result <= 11
		policy < 1 || policy > 4 || result == policy
		(result == 0) == (policy == 0 && (audience == 1 || (audience == 2 && !worker)
			|| (audience == 3 && worker)) && rank >= 1 && rank <= 4 && needs >= 1 && needs <= rank
			&& (!worker || agent_tick) && (children || (!workspace && !below))
			&& (workspace || !single || !occupied))
		(result == 6) == (policy == 0 && worker && audience == 2 && rank >= 1 && rank <= 4 && needs >= 1 && needs <= 4)
		result != 7 || (worker && !agent_tick)
		result != 8 || (workspace && !children)
		result != 9 || (below && !workspace && !children)
		(result == 10) == (policy == 0 && rank >= 1 && rank < needs && needs <= 4
			&& (audience == 1 || (audience == 2 && !worker) || (audience == 3 && worker))
			&& (!worker || agent_tick) && (children || (!workspace && !below)))
		result != 11 || (!workspace && single && occupied && rank >= needs)
{
	if policy >= 1 && policy <= 4 { return policy }
	if policy != 0 || rank < 1 || rank > 4 || needs < 1 || needs > 4
		|| audience < 1 || audience > 3 || (!worker && audience == 3) {
		return 5
	}
	if worker && audience == 2 { return 6 }
	if worker && !agent_tick { return 7 }
	if workspace && !children { return 8 }
	if !workspace && below && !children { return 9 }
	if rank < needs { return 10 }
	if !workspace && single && occupied { return 11 }
	return 0
}

// A person gets a maker grant. A worker relies on inherited Admin to
// retain access when the new workspace blocks lesser inherited roles.
pub fn creation_private(worker bool, closed bool, parent int) bool
	ensures
		result == (parent >= 1 && parent <= 4 && (!worker || !closed || parent == 4))
		!worker || !closed || !result || parent == 4
{
	if parent < 1 || parent > 4 { return false }
	return !worker || !closed || parent == 4
}

// A registration change invalidates every reader. A policy-only change
// affects a single name even if the effective layer alone has changed.
pub fn creation_change(same_registration bool, same_policy bool, same_layer bool) int
	ensures
		(result == 2) == !same_registration
		(result == 1) == (same_registration && (!same_policy || !same_layer))
		(result == 0) == (same_registration && same_policy && same_layer)
		result >= 0 && result <= 2
{
	if !same_registration { return 2 }
	if !same_policy || !same_layer { return 1 }
	return 0
}

// A visible item must also be readable at the selected place. Refuse
// releasing a reference over a revision, binding or permission change.
pub fn creation_read(visible bool, rank int, same bool, signed bool, cancelled bool) bool
	ensures
		result == (visible && rank > 0 && rank <= 4 && same && signed && !cancelled)
{
	return visible && rank > 0 && rank <= 4 && same && signed && !cancelled
}
