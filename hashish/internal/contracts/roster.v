module contracts

// Only the signed-in owner CLI can select an organization or bind a role.
pub fn roster_command(command string, count int) bool
	ensures
		result == (((command == 'radius-sync' || command == 'radius-watch'
			|| command == 'radius-show' || command == 'radius-disconnect') && count == 2)
			|| ((command == 'radius-grant' || command == 'radius-revoke') && count == 4))
{
	if command == 'radius-grant' || command == 'radius-revoke' { return count == 4 }
	return count == 2 && (command == 'radius-sync' || command == 'radius-watch'
		|| command == 'radius-show' || command == 'radius-disconnect')
}

pub fn roster_manage(owner bool, direct bool, reviewed bool, same bool) bool
	ensures
		result == (owner && direct && reviewed && same)
		!result || (owner && same)
{
	return owner && direct && reviewed && same
}

// Both GETs stay at the exact issuer origin. Discovery aliases are not
// permission to send the bearer to a second Radius deployment.
pub fn roster_endpoint(origin bool, organization bool, list string, verified bool, current bool) bool
	ensures
		result == (origin && organization && (list == 'members' || list == 'groups')
			&& verified && current)
		!result || (origin && verified && current)
{
	if !origin || !organization || !verified || !current { return false }
	return list == 'members' || list == 'groups'
}

pub fn roster_member(valid bool, unique bool, connecting bool) int
	ensures
		(result == -1) == (!valid || !unique)
		(result == 0) == (valid && unique && connecting)
		(result == 1) == (valid && unique && !connecting)
{
	if !valid || !unique { return -1 }
	if connecting { return 0 }
	return 1
}

pub fn roster_limits(people int, groups int, memberships int) bool
	ensures
		result == (people >= 0 && people <= 2048 && groups >= 0 && groups <= 1024
			&& memberships >= 0 && memberships <= 8192)
{
	return people >= 0 && people <= 2048 && groups >= 0 && groups <= 1024
		&& memberships >= 0 && memberships <= 8192
}

// A later sync or disconnect wins even if an older HTTP response arrives
// last. Only a complete snapshot can authorize groups or confirm deletion.
// -1 superseded, 0 suspend, 1 replace people only, 2 commit both lists.
pub fn roster_apply(current bool, approved bool, people bool, memberships bool, groups bool) int
	ensures
		result >= -1 && result <= 2
		(result == -1) == !current
		(result > 0) == (current && approved && people)
		(result == 2) == (current && approved && people && memberships && groups)
{
	if !current { return -1 }
	if !approved || !people { return 0 }
	if !memberships || !groups { return 1 }
	return 2
}

pub fn roster_keep_grant(confirmed bool, present bool) bool
	ensures
		result == (!confirmed || present)
		result || (confirmed && !present)
{
	return !confirmed || present
}

// Five minutes until the next refresh plus one minute of grace for
// in-flight I/O. No access on clock rollback or at the expiry instant.
pub fn roster_deadline(checked i64) i64
	ensures
		(result == 0) == (checked <= 0 || checked > 9223372036854415807)
		result == 0 || (result > checked && result - checked == 360000)
{
	if checked <= 0 || checked > 9223372036854415807 { return 0 }
	return checked + 360000
}

pub fn roster_fresh(checked i64, now i64) bool
	ensures
		result == (checked > 0 && checked <= 9223372036854415807
			&& now >= checked && now < checked + 360000)
		!result || (checked > 0 && now >= checked)
{
	deadline := roster_deadline(checked)
	return deadline > 0 && now >= checked && now < deadline
}

pub fn roster_assign(remove bool, authorized bool, active bool, known bool, role bool, exists bool, count int) int
	ensures
		result >= -1 && result <= 2
		(result == 2) == (authorized && remove && exists)
		(result == 1) == (authorized && !remove && active && known && role
			&& !exists && count >= 0 && count < 128)
		result < 0 || authorized
		result != 0 || (remove != exists)
{
	if !authorized { return -1 }
	if remove {
		if exists { return 2 }
		return 0
	}
	if !active || !known || !role { return -1 }
	if exists { return 0 }
	if count < 0 || count >= 128 { return -1 }
	return 1
}

pub fn roster_access(fresh bool, membership bool, assigned bool, eligible bool, owner bool) bool
	ensures
		result == (fresh && membership && assigned && eligible && !owner)
		!result || (fresh && membership && !owner)
{
	return fresh && membership && assigned && eligible && !owner
}

pub fn roster_next(verified bool) int
	ensures
		(result == 300000) == verified
		(result == 60000) == !verified
{
	if verified { return 300000 }
	return 60000
}

pub fn roster_report(failed bool, previous int) bool
	ensures
		result == (failed && previous == 1)
{
	return failed && previous == 1
}
