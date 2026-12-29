module contracts

// Ordinary group grants never override a direct refusal. An explicit
// Admin (4) is handled in the separate administrative pass.
fn workspace_ordinary_refusal(distance int, seen bool, rank int) bool
	ensures
		!result
{
	allowed := workspace_group(distance, -1, false, seen, rank)
	return allowed && workspace_choice(0, rank) != 0
}

// After a private boundary the group scan stops. Any weaker ordinary
// role above the boundary is ineligible even if it would win a tie.
fn workspace_private_step(rank int, elevated bool, blocked bool) bool
	ensures
		!blocked || !result || (rank >= 0 && rank <= 4 && (rank == 4 || elevated))
		!blocked || rank != 4 || result
{
	if workspace_admin(rank, elevated) { return true }
	if blocked { return false }
	return workspace_group(1, -1, false, false, rank) && workspace_choice(-1, rank) == 2
}

// A membership survives provider replacement only if another source
// remains. Losing the last one removes that group's administrative path.
fn workspace_member_lost(kept bool, other bool, member bool, together bool) bool
	ensures
		result == (kept || other)
{
	removed := people_remove_row(false,false,false,true,kept)
	admin := (!removed || other) && workspace_admin(4,false)
	return workspace_group_access(true,2,false,admin,member,together) == 2
}

// Grant-dependent writes are checked against the same head under the
// writer lease. Expiry, revocation and clock rollback must all deny.
fn workspace_timed_write(begin i64, commit i64, until i64, expected int, revision int,
	found bool, active bool, cancelled bool) bool
	ensures
		!result || (commit >= begin && begin >= 0 && commit <= 9007199254740991)
		!result || until == 0 || commit < until
		!result || (expected == revision && expected >= 0 && expected < 2147483647)
		!result || (found && active && !cancelled)
{
	auth := fixture_identity(true, active, true, found)
	admin := workspace_admin(2,workspace_elevation(begin,until))
	access := workspace_group_access(true,2,false,admin,true,true)
	return auth && access == 2 && commit >= begin && workspace_elevation(commit,until)
		&& chord_commit(expected,revision,0,false) == 1
		&& people_publish(active,true,cancelled,expected,7,1)
}

// Recovery rebinds the directory, never the previous host's sign-in.
fn workspace_restarted(live bool, owner bool, admin bool, member bool, same_host bool) bool
	ensures
		!result || (live && same_host && admin)
{
	auth := fixture_identity(true,live,true,same_host)
	return auth && workspace_group_access(true,2,owner,admin,member,false) == 2
}
