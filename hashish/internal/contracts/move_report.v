module contracts

// A signed preview and the write use the same checks. The parent is
// always the held workspace. Do not inspect structural reasons on denial.
pub fn move_authorized(parent_move bool, destination_move bool, child_share bool) bool
	ensures
		result == (parent_move && destination_move && child_share)
		!parent_move || !destination_move || !child_share || result
{
	return parent_move && destination_move && child_share
}

// 0 denied, 1 stale edge, 2 already there, 3 cycle, 4 unregistered
// kind, 5 allowed, 6 leaf or unknown destination. A same-place retry writes nothing.
pub fn move_outcome(permitted bool, below_parent bool, same bool, descendant bool, declared bool, container bool) int
	ensures
		result >= 0 && result <= 6
		(result == 0) == !permitted
		(result == 1) == (permitted && !below_parent)
		(result == 2) == (permitted && below_parent && same)
		(result == 3) == (permitted && below_parent && !same && descendant)
		(result == 4) == (permitted && below_parent && !same && !descendant && !declared)
		(result == 6) == (permitted && below_parent && !same && !descendant && declared && !container)
		(result == 5) == (permitted && below_parent && !same && !descendant && declared && container)
{
	if !permitted { return 0 }
	if !below_parent { return 1 }
	if same { return 2 }
	if descendant { return 3 }
	if !declared { return 4 }
	if !container { return 6 }
	return 5
}

pub fn move_candidate(can_move bool, leaf bool, current bool, self bool) bool
	ensures
		result == (can_move && !leaf && !current && !self)
{
	return can_move && !leaf && !current && !self
}

// Local items travel with the workspace. A new override of the same
// kind keeps that capability available to a new agent.
pub fn move_loses_item(above bool, given bool, replaced bool, retained bool, agent_access bool) bool
	ensures
		result == (above && given && !replaced && !retained && agent_access)
		!result || agent_access
{
	if !above || !given || replaced || retained { return false }
	return agent_access
}

// A lost row missing from the caller's authorized parent projection
// contributes only to the count. No ID, name or other row fields.
pub fn move_disclosure(lost bool, visible bool) int
	ensures
		(result == 0) == !lost
		(result == 1) == (lost && !visible)
		(result == 2) == (lost && visible)
		result >= 0 && result <= 2
{
	if !lost { return 0 }
	return if visible { 2 } else { 1 }
}

pub fn move_loses_party(above bool, before bool, after bool) bool
	ensures
		result == (above && before && !after)
{
	return above && before && !after
}

// The archive notice qualifies the report, but is not itself a loss.
pub fn move_empty(items int, hidden_items int, parties int, hidden_parties int, roles int, invites int, choices int) bool
	ensures
		result == (items == 0 && hidden_items == 0 && parties == 0 && hidden_parties == 0 && roles == 0 && invites == 0 && choices == 0)
{
	if items != 0 || hidden_items != 0 || parties != 0 || hidden_parties != 0 { return false }
	return roles == 0 && invites == 0 && choices == 0
}

pub fn move_reference(lost bool, count int, message bool) bool
	ensures
		result == (lost && count > 0 && message)
{
	return lost && count > 0 && message
}

// Stored choices can finish after an edit, expiry or service restart.
// Suppress both successes and errors from a superseded snapshot.
pub fn move_current(origin bool, revision bool, generation bool, clock_ok bool, permission bool, cancelled bool) bool
	ensures
		result == (origin && revision && generation && clock_ok && permission && !cancelled)
		!result || (!cancelled && permission && generation && revision)
{
	if cancelled || !permission || !clock_ok { return false }
	return origin && revision && generation
}
