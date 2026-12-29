module contracts

// Restoring a held, once-valid token cannot restore an owner's authority
// after the paired flag and root role have been withdrawn.
fn people_former_owner(active bool, found bool, target bool) bool
	ensures
		!result
{
	token := fixture_identity(true, active, true, found)
	revoked := people_owner_change(true, false, true, false, false, true, false)
	still_owner := revoked != 3
	return people_owner_change(false, token && still_owner, target, false, false,
		false, true) == 2 || people_role_write(token && still_owner, true, true, true, true, false)
}

// A concurrent revoke advances the Chord head. A write prepared against
// the old snapshot must never publish, even if its sign-in remains live.
fn people_owner_commit(active bool, found bool, intact bool, cancelled bool, enrolled bool,
	expected int, now int) bool
	ensures
		result == (active && found && intact && !cancelled && !enrolled && expected == now
			&& now >= 0 && now < 2147483647)
{
	owner := fixture_identity(true, active, true, found)
	command := people_owner_change(false, owner, true, false, enrolled, false, true)
	return command == 2 && chord_commit(expected, now, 0, false) == 1
		&& people_publish(active, intact, cancelled, expected, 5, 2)
}

fn people_owner_restart(enrolled bool, admin bool, role bool, machine bool) bool
	ensures
		result == (!enrolled && admin && role)
{
	promotion := people_owner_change(true, false, true, machine, enrolled, false, true)
	return promotion == 2 && people_owner_row(machine, true, role, admin, enrolled)
}

fn people_membership_preserved(thing bool, keep bool) bool
	ensures
		result
{
	removed := people_remove_row(true, !thing, thing, false, false)
	replaced := people_remove_row(false, !thing, thing, false, keep)
	return !removed && !replaced
}

fn people_scan_resume(total int, same bool) bool
	ensures
		result == (same && total > 100 && total <= 4096)
{
	first := people_cursor(true, 0, total, 100)
	return first == 100 && total > first && people_cursor(same, first, total, 100) > first
}
