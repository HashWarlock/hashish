module contracts

// Role ranks are none (0), viewer, participant, editor and admin (4).
// The administrative pass crosses private boundaries and explicit None.
// It never inherits plugin extras from the row alongside an elevation.
pub fn workspace_admin(rank int, elevated bool) bool
	ensures
		result == (rank >= 0 && rank <= 4 && (elevated || rank == 4))
		!result || rank == 4 || elevated
{
	if rank < 0 || rank > 4 { return false }
	return elevated || rank == 4
}

// Merge the nearest direct role with the closest eligible group level.
// -1 denotes no row. Output 0 denies, 1 keeps the direct answer and 2
// selects a group. This decision follows the administrative pass.
pub fn workspace_choice(own int, group int) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (own >= -1 && own <= 3 && group >= -1 && group <= 3)
		own != 0 || result == 0
		(result == 2) == (own >= -1 && own != 0 && group > 0 && group <= 3 && group > own)
		(result == 1) == (own > 0 && own < 4 && group >= -1 && own >= group)
{
	if own < -1 || own > 3 || group < -1 || group > 3 || own == 0 { return 0 }
	if group > 0 && group > own { return 2 }
	if own > 0 { return 1 }
	return 0
}

// Only the nearest group level contributes and a direct row preempts
// groups on its own level. A group's nearest None blocks that group alone.
pub fn workspace_group(index int, nearest int, own_here bool, seen bool, rank int) bool
	ensures
		result == (index >= 0 && index <= 128 && (nearest == -1 || nearest == index)
			&& !own_here && !seen && rank > 0 && rank < 4)
		!result || (!seen && !own_here)
{
	return index >= 0 && index <= 128 && (nearest == -1 || nearest == index)
		&& !own_here && !seen && rank > 0 && rank < 4
}

// Grant deadlines are UTC milliseconds. Zero means until taken back.
pub fn workspace_elevation(now i64, until i64) bool
	ensures
		result == (now >= 0 && now <= 9007199254740991 && until <= 9007199254740991
			&& (until == 0 || until > now))
		!result || until == 0 || now < until
{
	return now >= 0 && now <= 9007199254740991 && until <= 9007199254740991
		&& (until == 0 || until > now)
}

// 0 denied, 1 visible, 2 may change. Manager kinds are 1 for people,
// 2 for a workspace and 3 for an external provider.
pub fn workspace_group_access(found bool, manager int, owner bool, admin bool,
	member bool, together bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (found && ((manager == 1 && owner) || (manager == 2 && admin)))
		result != 1 || (owner || member || together)
		result == 0 || (found && manager >= 1 && manager <= 3)
		manager != 3 || result < 2
{
	if !found || manager < 1 || manager > 3 { return 0 }
	if (manager == 1 && owner) || (manager == 2 && admin) { return 2 }
	if owner || member || together { return 1 }
	return 0
}
