module contracts

// Ranks are those of workspace_roles.v. An opening from a descendant
// needs presence there. Only the item's own side can exceed participant.
pub fn item_rank(home int, denied bool, below bool, through int) int
	ensures
		result >= 0 && result <= 4
		result == 0 || (home >= 0 && home <= 4 && through >= 0 && through <= 4)
		below || home < 0 || home > 4 || through < 0 || through > 4 || result == home
		!below || (through > 0 && (!denied || home > 0)) || result == 0
		result <= 2 || result == home
		result <= home || result == 0 || (below && result <= through && result <= 2)
		!below || home < 0 || home > 4 || through <= 0 || through > 4 || result >= home
		!below || denied || home < 0 || home > 4 || through <= 0 || through > 4 || result >= through || result >= 2
{
	if home < 0 || home > 4 || through < 0 || through > 4 { return 0 }
	if !below { return home }
	if (home == 0 && denied) || through == 0 { return 0 }
	capped := if through > 2 { 2 } else { through }
	return if home >= capped { home } else { capped }
}

// Sharing a targeted link adds a second authorization check to the
// workspace check. Server setup bypasses role checks, never placement.
pub fn item_share(available bool, trusted bool, admin bool, targeted bool, rank int) bool
	ensures
		result == (available && (trusted || (admin && (!targeted || rank == 4))))
		!result || !targeted || trusted || (rank == 4 && admin)
{
	return available && (trusted || (admin && (!targeted || rank == 4)))
}

// Compose with link_gate. 0 invalid, 1 expired, 2 continue, 3 gone
// and clear the link, 4 gone but keep the link (target unavailable).
pub fn item_visit(gate int, live bool, available bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (gate < 1 || gate > 2)
		(result == 1) == (gate == 1 && live)
		(result == 2) == (gate == 2 && live && available)
		(result == 3) == ((gate == 1 || gate == 2) && !live)
		(result == 4) == (gate == 2 && live && !available)
{
	if gate < 1 || gate > 2 { return 0 }
	if !live { return 3 }
	if gate == 1 { return 1 }
	return if available { 2 } else { 4 }
}

// Fixed tree: only the nearest live ancestor may restore a branch.
// A repeated operation is harmless. 0 refused, 1 unchanged, 2 archive,
// 3 restore. The root and retired lines are never eligible.
pub fn item_archive(eligible bool, direct bool, above bool, nearest bool, hidden bool, archive bool) int
	ensures
		result >= 0 && result <= 3
		result == 0 || (eligible && above)
		(result == 2) == (eligible && above && archive && direct && !hidden)
		(result == 3) == (eligible && above && !archive && nearest && hidden)
		(result == 1) == (eligible && above && archive == hidden && (!archive || direct))
{
	if !eligible || !above || (archive && !direct) { return 0 }
	if archive == hidden { return 1 }
	if archive { return 2 }
	return if nearest { 3 } else { 0 }
}

// A restore unblocks the path and precisely those descendants taken
// by the same archive. A separately archived branch retains its stamp.
pub fn item_restore(path bool, subtree bool, stamp i64, target i64) bool
	ensures
		result == (stamp > 0 && target > 0 && (path || (subtree && stamp == target)))
		!result || path || (subtree && stamp == target)
{
	return stamp > 0 && target > 0 && (path || (subtree && stamp == target))
}
