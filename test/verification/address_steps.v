module contracts

fn address_after_edit(before bool, remove bool, add bool, role int, live bool, approved bool,
	same bool, count int) bool
	ensures
		before || !result || (role == 4 && live && approved && same && add && count >= 0 && count <= 32)
		(role != 4 || !live || !approved || !same || count < 0 || count > 32) || result == (add || (before && !remove))
		(role == 4 && live && approved && same && count >= 0 && count <= 32) || result == before
{
	first := address_access(4, true, true, true)
	now := address_access(role, live, approved, true)
	commit := address_commit(first, now, same, count)
	after := if commit { address_position(before, remove, add) != 0 } else { before }
	return address_route(false, true, true, after, false)
}

fn address_removed(also_contributed bool, restored bool, loaded bool) bool
	ensures
		result == (loaded && (restored || also_contributed))
{
	removed := address_position(true, true, false)
	current := address_position(removed > 0, false, restored)
	return address_route(false, true, loaded, current > 0, also_contributed)
}
