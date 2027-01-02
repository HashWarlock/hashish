module contracts

fn move_revoke_at_either_end(first bool, last bool, share bool, same bool, stale bool) bool
	ensures
		result
{
	a := move_authorized(first, last, share)
	verdict := move_outcome(a, !stale, same, false, true, true)
	return (verdict == 0) == (!first || !last || !share)
}

fn move_retry_after_success(retry bool) bool
	ensures
		result
{
	a := move_authorized(true, true, true)
	return move_outcome(a, false, retry, false, true, true) == 1
		&& move_outcome(a, true, true, false, false, false) == 2
		&& !move_candidate(true, false, true, false)
}

fn move_descendant_access(is_child bool, registered bool) bool
	ensures
		result
{
	return !move_candidate(true, true, false, false)
		&& !move_candidate(true, false, false, true)
		&& move_outcome(true, true, false, true, registered, is_child) == 3
		&& move_outcome(true, true, false, false, false, registered) == 4
		&& move_outcome(true, true, false, false, true, false) == 6
}

fn move_unreadable_item(above bool, agent bool) bool
	ensures
		result
{
	lost := move_loses_item(above, true, false, false, agent)
	preview := move_disclosure(lost, false)
	return preview != 2 && ((preview == 1) == (above && agent))
}

fn move_no_loss_on_replacement(access bool) bool
	ensures
		result
{
	return !move_loses_item(true, true, true, false, access)
		&& !move_loses_item(false, true, false, false, access)
		&& !move_loses_item(true, true, false, true, access)
}

fn move_membership_survives(present bool, visible bool) bool
	ensures
		result
{
	return move_disclosure(move_loses_party(true, present, true), visible) == 0
		&& move_disclosure(move_loses_party(false, present, false), visible) == 0
		&& move_disclosure(move_loses_party(true, true, false), false) == 1
}

fn move_incomplete_choice(count int) bool
	ensures
		result
{
	return !move_reference(false, count, true) && !move_reference(true, count, false)
		&& !move_reference(true, 0, true) && !move_empty(0, 0, 0, 0, 0, 0, 1)
}

fn move_report_interrupted(ready bool) bool
	ensures
		result
{
	return !move_current(true, false, true, true, ready, false)
		&& !move_current(true, true, true, true, ready, true)
		&& !move_current(true, true, true, true, false, false)
		&& !move_current(true, true, false, true, ready, false)
}
