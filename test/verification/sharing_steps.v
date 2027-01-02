module contracts

fn sharing_revoked_during_rename(valid bool, label bool, manager bool, item bool) int
	ensures
		result == 0
{
	admit := sharing_admit(false, false, manager, item, true, true, true)
	return sharing_refresh(valid, admit, false, false, sharing_route(false, label, true, true) == 1)
}

fn sharing_editor_cannot_preview(item bool, entered bool, shares bool) int
	ensures
		result == 0
{
	return sharing_refresh(true, sharing_admit(true, true, false, item, true, entered, shares), true, false, false)
}

fn sharing_item_disappears(reset bool, changed bool, patch bool) int
	ensures
		result == 1
{
	return sharing_refresh(true, sharing_admit(true, false, true, true, false, true, true), reset, changed, patch)
}

fn sharing_agents_only(manager bool, shares bool, changed bool) int
	ensures
		(result >= 2) == shares
{
	return sharing_refresh(true, sharing_admit(true, false, manager, true, true, false, shares), false, changed, true)
}

fn sharing_rebound_setter(changed bool, structural bool) int
	ensures
		(result == 3) == (!changed && !structural)
		(result == 4) == (changed || structural)
{
	route := sharing_route(structural, true, false, true)
	return sharing_refresh(true, 2, route == 2, changed, route == 1)
}

fn sharing_agent_no_page(live bool, visible bool, direct bool, member bool, home bool) bool
	ensures
		!result
{
	seen := sharing_session(live, visible)
	return seen != 0 && sharing_opens(true, true, direct, member, home)
}

fn sharing_capped_admin(stored int) int
	ensures
		result == 4
{
	return sharing_set(true, stored, 2)
}

fn sharing_invisible_member(depth int, best int, earlier bool) bool
	ensures
		!result
{
	return sharing_opens(false, true, false, sharing_nearer(false, depth, best, earlier), false)
}

fn sharing_retained_by_group(before int, role int) bool
	ensures
		!result
{
	if role < 1 || role > 4 { return false }
	return sharing_loses(true, before, role)
}
