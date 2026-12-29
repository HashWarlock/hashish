module contracts

// Only a known person is eligible. An owner's list includes everyone.
// Other managers need a workspace where both parties are present.
pub fn group_offered(known bool, owner bool, together bool) bool
	ensures
		result == (known && (owner || together))
		!result || known
		owner || !result || together
{
	return known && (owner || together)
}

// 1 add, 2 remove a membership, 3 rename, 4 delete the group.
// A membership removal does not require offering that person anew.
// Deletion is a workspace action and requires Share there as well.
pub fn group_edit(action int, signed bool, manager bool, offered bool, share bool) bool
	ensures
		!result || (signed && manager && action >= 1 && action <= 4)
		!result || action != 1 || offered
		!result || action != 4 || share
		result == (signed && manager && ((action == 1 && offered) || action == 2
			|| action == 3 || (action == 4 && share)))
{
	if !signed || !manager { return false }
	if action == 1 { return offered }
	if action == 4 { return share }
	return action == 2 || action == 3
}

// A prepared write still needs the original session, the unchanged
// snapshot and a fresh grant when the writer owns the commit lease.
pub fn group_turn(opened i64, now i64, live bool, current bool) bool
	ensures
		result == (live && current && opened >= 0 && now >= opened && now <= 9007199254740991)
		!result || (live && current && now >= opened)
{
	return live && current && opened >= 0 && now >= opened && now <= 9007199254740991
}

// Only the named group's row, memberships, roles and elevations go.
// A person, another group and a grant by this group are independent.
pub fn group_purge(kind int, matches bool) bool
	ensures
		result == (matches && kind >= 1 && kind <= 4)
		!matches || (kind >= 1 && kind <= 4) || !result
{
	return matches && kind >= 1 && kind <= 4
}

// 0 denied, 1 same visible state, 2 first or changed state. An expired
// or closed handle may not return even its last successful snapshot.
pub fn group_observation(held bool, live bool, allowed bool, prior bool, same bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!held || !live || !allowed)
		(result == 1) == (held && live && allowed && prior && same)
		(result == 2) == (held && live && allowed && (!prior || !same))
{
	if !held || !live || !allowed { return 0 }
	if prior && same { return 1 }
	return 2
}

// The member sheet hides removal for a reader and a provider-only row.
// Code 2 warns the manager that another source keeps the person in.
pub fn group_removal(manager bool, removable bool, kept bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!manager || !removable)
		(result == 2) == (manager && removable && kept)
		(result == 1) == (manager && removable && !kept)
{
	if !manager || !removable { return 0 }
	if kept { return 2 }
	return 1
}
