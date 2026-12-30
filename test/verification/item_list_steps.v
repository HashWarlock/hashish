module contracts

fn list_agent_only_for_person(rank int, fixed bool, kept bool) int
	ensures
		result == 0 || (result == 1 && !fixed && !kept)
{
	opens := list_tick(rank, 2, 3, false)
	return list_exposure(1, opens, true, true, true, true, true, true, false, fixed, kept)
}

fn list_none_even_for_owner(here bool, management bool) int
	ensures
		result == 0
{
	return list_exposure(1, list_tick(4, 1, 0, false), false, management, here, true, true, true, true, false, false)
}

fn list_hidden_never_shares(parent bool, hide bool, rank int) bool
	ensures
		!result
{
	return list_share(list_candidate(true, false, false, parent, hide, 0, true), true, rank)
}

fn list_off_path_private(hidden bool, present bool, home bool, opens bool) int
	ensures
		result == 0
{
	at := list_candidate(false, home, !hidden, true, true, 0, true)
	answer := list_exposure(at, opens, true, true, home, true, true, true, true, false, false)
	return list_placement(answer, present, home, hidden, true)
}

fn list_guest_needs_tick(rank int, home bool, under_ok bool) int
	ensures
		result == 0 || (home && under_ok && rank >= 1 && rank <= 4 && result == 1)
{
	opens := list_tick(rank, 1, 1, false)
	answer := list_exposure(1, opens, true, true, home, true, true, true, false, false, false)
	return list_placement(answer, false, home, false, under_ok)
}

fn list_revoke_before_patch(in_scope bool, affected bool, shape bool) int
	ensures
		result == 0
{
	route := list_route(false, in_scope, affected, shape)
	return list_refresh(true, false, route == 2, false, route == 1)
}

fn list_rename_scoped(in_scope bool, affected bool, changed bool) int
	ensures
		(result == 1) == (!changed && (!in_scope || !affected))
		(result == 2) == (!changed && in_scope && affected)
		(result == 3) == changed
{
	route := list_route(false, in_scope, affected, false)
	return list_refresh(true, true, route == 2, changed, route == 1)
}
