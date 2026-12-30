module contracts

// The directory of one person's assignments is reserved to owners.
// Workspace previews instead need Share at the place being inspected.
pub fn detail_allowed(person_roles bool, owner bool, manager bool) bool
	ensures
		result == ((person_roles && owner) || (!person_roles && manager))
{
	return if person_roles { owner } else { manager }
}

// Expired and exhausted links keep their people until revocation.
// An unavailable thing or a different workspace hides both projections.
pub fn detail_visible(same bool, available bool, people bool, open bool, brought bool) bool
	ensures
		result == (same && available && (people || open || brought))
{
	return same && available && (people || open || brought)
}

// Revocation ignores the source being retired. Count another grant
// only at a live place, excluding automatic and self-granted rows.
pub fn detail_keeps(live bool, retired bool, own bool, system bool) bool
	ensures
		result == (live && !retired && !own && !system)
{
	return live && !retired && !own && !system
}

// Never fall back to a server grant when a link was made by an agent.
pub fn detail_inviter(agent bool, live bool, admin bool, grouped bool, manages bool, usable bool, people_group bool) bool
	ensures
		result == (live && admin && (!grouped || (manages && usable && (!agent || !people_group))))
		!agent || live || !result
		!agent || !grouped || !result || manages
{
	if !live || !admin { return false }
	if !grouped { return true }
	return manages && usable && (!agent || !people_group)
}

pub fn detail_agent(share bool, own_row bool, matched bool, viewer bool, worker bool) bool
	ensures
		result == (share && own_row && matched && viewer && worker)
{
	return share && own_row && matched && viewer && worker
}
