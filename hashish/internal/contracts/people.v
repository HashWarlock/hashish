module contracts

// Only the privileged fixture path or a current signed-in owner can
// change ownership. An existing flag is a no-op, including a false flag
// with an independently granted role. 0 refuse, 1 keep, 2 grant, 3 revoke.
pub fn people_owner_change(server bool, signed_owner bool, found bool, machine bool,
	enrolled bool, current bool, wanted bool) int
	ensures
		result >= 0 && result <= 3
		result != 0 || (!server && !signed_owner) || !found || (machine && !wanted)
			|| (enrolled && wanted && !current)
		result == 0 || ((server || signed_owner) && found)
		!machine || wanted || result == 0
		(result == 2) == ((server || signed_owner) && found && !current && wanted && !enrolled)
		(result == 3) == ((server || signed_owner) && found && current && !wanted && !machine)
		result != 1 || current == wanted
{
	if (!server && !signed_owner) || !found || (machine && !wanted) { return 0 }
	if current == wanted { return 1 }
	if !wanted { return 3 }
	if enrolled { return 0 }
	return 2
}

// Owner flags and the system's root Admin grants must agree at every
// durable boundary. In particular, no snapshot may demote the machine.
pub fn people_owner_row(machine bool, owner bool, system_row bool, admin bool, enrolled bool) bool
	ensures
		result == ((!machine || owner) && owner == system_row && (!owner || (admin && !enrolled)))
		!result || !machine || (owner && system_row && admin)
		!result || !enrolled || !owner
{
	if machine && !owner { return false }
	if owner != system_row { return false }
	return !owner || (admin && !enrolled)
}

// A role at a workspace cannot overwrite an owner's system row. A
// workspace-managed group is limited to the place that manages it here.
pub fn people_role_write(permitted bool, place bool, party bool, in_scope bool,
	root bool, owner bool) bool
	ensures
		result == (permitted && place && party && in_scope && !(root && owner))
		!result || permitted
		!root || !owner || !result
{
	return permitted && place && party && in_scope && !(root && owner)
}

// Remove member keeps named provider rows and a thing's own membership.
// Synchronization and explicit removal can only touch the named source.
pub fn people_remove_row(all_manual bool, named bool, thing bool, same_source bool, keep bool) bool
	ensures
		result == ((all_manual && !named && !thing) || (!all_manual && same_source && !keep))
		all_manual || same_source || !result
		!all_manual || (!named && !thing) || !result
{
	if all_manual { return !named && !thing }
	return same_source && !keep
}

// A scan may only continue at the same revision and inside the result.
pub fn people_cursor(same bool, offset int, total int, limit int) int
	ensures
		result >= -1
		result == -1 || (same && offset >= 0 && offset <= result && result <= total && total <= 4096)
		result == -1 || result - offset <= limit
		result == -1 || result == total || result - offset == limit
		(result == -1) == (!same || offset < 0 || total < offset || total > 4096
			|| (limit != 1 && limit != 100))
{
	if !same || offset < 0 || total < offset || total > 4096 || (limit != 1 && limit != 100) {
		return -1
	}
	if total - offset <= limit { return total }
	return offset + limit
}

pub fn people_publish(active bool, intact bool, cancelled bool, revision int, rows int, edits int) bool
	ensures
		result == (active && intact && !cancelled && revision >= 0 && revision < 2147483647
			&& rows >= 3 && rows <= 4096 && edits >= 1 && edits <= 256)
		!result || (active && intact && !cancelled)
{
	return active && intact && !cancelled && revision >= 0 && revision < 2147483647
		&& rows >= 3 && rows <= 4096 && edits >= 1 && edits <= 256
}
