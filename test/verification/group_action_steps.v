module contracts

// A previously visible picker result never authorizes the append on
// its own. A lost meeting, revoked manager or absent person blocks it.
fn group_add_commit(live bool, found bool, manager bool, owner bool, together bool, known bool,
	opened i64, instant i64, head int, revision int, cancelled bool) bool
	ensures
		!result || (manager && known && (owner || together))
		!result || (head == revision && head >= 0 && head < 2147483647)
		!result || (instant >= opened && opened >= 0 && live && found && !cancelled)
{
	signed := fixture_identity(true, live, true, found)
	allowed := group_edit(1, signed, manager, group_offered(known, owner, together), false)
	return group_turn(opened, instant, live, allowed) && chord_commit(head, revision, 0, false) == 1
		&& people_publish(live, true, cancelled, head, 9, 1)
}

fn group_expired_at_commit(started i64, now i64, until i64, member bool) bool
	ensures
		!result || until == 0 || now < until
		!result || now >= started
{
	admin := workspace_admin(2, workspace_elevation(now, until))
	manager := workspace_group_access(true, 2, false, admin, member, true) == 2
	return group_turn(started, now, true, group_edit(2, true, manager, false, false))
}

fn group_delete_commit(manager bool, share bool, signed bool, revision int, cancelled bool,
	changes int) bool
	ensures
		!result || (manager && share && signed && !cancelled)
		!result || (changes >= 1 && changes <= 256 && revision >= 0 && revision < 2147483647)
{
	return group_edit(4, signed, manager, false, share)
		&& people_publish(true, true, cancelled, revision, 5, changes)
}

// The deletion can commit using the group's own grant. The resulting
// denial removes access immediately, including on a previously held view.
fn group_delete_view(reader bool, owner bool, member bool, other bool) bool
	ensures
		!result
{
	deleted := group_edit(4, true, true, false, true) && group_purge(1, true)
	access := workspace_group_access(!deleted, 2, owner, reader, member, other)
	return group_observation(true, true, access > 0, true, true) > 0
}

fn group_provider_remains(manager bool, named bool, present bool) bool
	ensures
		(result == (manager && present))
{
	manual := people_remove_row(true, false, false, false, false)
	provider := people_remove_row(true, named, !named, false, false)
	return group_removal(manager, manual, present) == 2 && !provider
}

fn group_provider_readonly(owner bool, member bool, admin bool, together bool, action int) bool
	ensures
		!result
{
	manager := workspace_group_access(true, 3, owner, admin, member, together) == 2
	return group_edit(action, true, manager, true, true)
}
