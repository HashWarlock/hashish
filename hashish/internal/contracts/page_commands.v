module contracts

// Hosted target commands, settings, invitation rows and Make group.
// Adapted from Pi's Things plugin (MIT, docs/vroom/PI-LICENSE).
// 1 Copy link, 2 Share, 3 Copy invite link. Share can open read-only.
pub fn target_command(action int, live bool, workspace bool, thing bool, root bool, base_ready bool,
	share bool) bool
	ensures
		result == (live && ((action == 1 && base_ready) ||
			((thing || (workspace && !root)) && (action == 2 || (action == 3 && share)))))
{
	if !live { return false }
	if action == 1 { return base_ready }
	return (thing || (workspace && !root)) && (action == 2 || (action == 3 && share))
}

// 0 withhold, 1 current origin, 2 published base, 3 frame base.
pub fn target_copy_origin(ready bool, named bool, safe bool, framed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!ready || (named && !safe))
		(result == 1) == (ready && !named && !framed)
		(result == 2) == (ready && named && safe && !framed)
		(result == 3) == (ready && (!named || safe) && framed)
{
	if !ready || (named && !safe) { return 0 }
	if framed { return 3 }
	if named { return 2 }
	return 1
}

pub fn target_command_live(visible bool, current bool, held i64, version i64, expires i64, now i64) bool
	ensures
		result == (visible && current && held > 0 && held == version && now > 0 && now < expires)
{
	return visible && current && held > 0 && held == version && now > 0 && now < expires
}

// Each action has a separate pending lifetime. A slow invite does not
// block copying the page link, even for the very same target.
pub fn target_command_begin(action int, closed bool, copying bool, inviting bool, writing bool) bool
	ensures
		result == (!closed && ((action == 1 && !copying) || (action == 2 && !inviting) ||
			(action == 3 && !writing)))
{
	if closed { return false }
	return (action == 1 && !copying) || (action == 2 && !inviting) || (action == 3 && !writing)
}

// Roles are ordered Viewer, Participant, Editor, Admin.
// 0 refuse, 1 single use, 2 unlimited.
pub fn target_invite_default(allowed bool, role int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (allowed && role == 3)
		(result == 2) == (allowed && role >= 0 && role < 3)
{
	if !allowed || role < 0 || role > 3 { return 0 }
	if role == 3 { return 1 }
	return 2
}

pub fn target_invite_lifetime(mode int) i64
	ensures
		result == 0 || result == 86400000
		(result > 0) == (mode == 1 || mode == 2)
{
	if mode == 1 || mode == 2 { return 86400000 }
	return 0
}

pub fn target_invite_open(expires i64, now i64, unlimited bool, used i64, uses i64) bool
	ensures
		result == (expires > now && now > 0 && used >= 0 && (unlimited || used < uses))
{
	return expires > now && now > 0 && used >= 0 && (unlimited || used < uses)
}

// 0 absent, 1 open, 2 used. Never offer an address for the second list.
pub fn target_invite_row(authorized bool, same_target bool, same_group bool, open bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (authorized && same_target && same_group && open)
		(result == 2) == (authorized && same_target && same_group && !open)
{
	if !authorized || !same_target || !same_group { return 0 }
	if open { return 1 }
	return 2
}

// 0 wait or deny, 1 revoke only, 2 also remove the access it gave.
pub fn target_revoke(allowed bool, present bool, loaded bool, current bool, confirmed bool, people int,
	remove bool) int
	ensures
		result >= 0 && result <= 2
		(result > 0) == (allowed && present && loaded && current && confirmed && people >= 0)
		(result == 2) == (allowed && present && loaded && current && confirmed && people > 0 && remove)
{
	if !allowed || !present || !loaded || !current || !confirmed || people < 0 { return 0 }
	if people > 0 && remove { return 2 }
	return 1
}

// 0 ignore, 1 retry creating, 2 link the existing group, 3 open it.
pub fn target_group_result(live bool, made bool, assigned bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (live && !made)
		(result == 2) == (live && made && !assigned)
		(result == 3) == (live && made && assigned)
{
	if !live { return 0 }
	if !made { return 1 }
	if !assigned { return 2 }
	return 3
}

// Return to the app that requested generic Settings. Otherwise move up
// to a present workspace on this target's path, or show no link.
pub fn target_settings_up(same bool, settings bool, source bool, registered bool, present bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (same && settings && source && registered)
		(result == 2) == (present && !(same && settings && source && registered))
{
	if same && settings && source && registered { return 1 }
	if present { return 2 }
	return 0
}

// An interactive confirmation belongs to a signed person and the exact
// positive revision previewed. Legacy service writes still require their
// independent actor and directory checks.
pub fn target_revoke_write(guarded bool, person bool, seen i64, current i64) bool
	ensures
		result == (!guarded || (person && seen > 0 && current == seen))
{
	if !guarded { return true }
	return person && seen > 0 && seen == current
}

pub fn target_group_submit(live bool, pending bool, made bool) bool
	ensures
		result == (live && !pending && !made)
{
	return live && !pending && !made
}
