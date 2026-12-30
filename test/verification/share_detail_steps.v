module contracts

fn detail_manager_cannot_enumerate_other_places(manager bool) bool
	ensures
		!result
{
	return detail_allowed(true, false, manager)
}

fn detail_dead_maker(admin bool, grouped bool, manages bool, usable bool) bool
	ensures
		!result
{
	return detail_inviter(true, false, admin, grouped, manages, usable, false)
}

fn detail_agent_cannot_invite_to_people_group(live bool, admin bool, manages bool) bool
	ensures
		!result
{
	return detail_inviter(true, live, admin, true, manages, true, true)
}

fn detail_revoked_never_discloses(available bool, open bool, brought bool) bool
	ensures
		!result
{
	return detail_allowed(false, true, false) && detail_visible(true, available, true, open, brought)
}

fn detail_stale_role_never_retains(own bool, system bool, retired bool) bool
	ensures
		!result
{
	return detail_keeps(false, retired, own, system)
}

fn detail_viewer_cannot_see_agents(owner bool, matched bool, worker bool) bool
	ensures
		!result
{
	return detail_agent(detail_allowed(false, owner, false), true, matched, true, worker)
}
