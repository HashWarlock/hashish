module contracts

// The authenticated host supplies a monotonically changing owner grant.
// A ticket is not a credential. Reissuing a role invalidates the old handle.
pub fn control_authority(active bool, issued i64, grant i64) bool
	ensures
		result == (active && issued > 0 && issued == grant)
{
	return active && issued > 0 && issued == grant
}

pub fn control_ticket(issued i64, now i64) bool
	ensures
		result == (issued >= 0 && now >= issued && now - issued < 3600000)
{
	if issued < 0 || now < issued { return false }
	return now - issued < 3600000
}

// First automatic run per server process, then one day from the start of
// the last completed run. An early clock reading never shortens this delay.
pub fn control_due(ready bool, automatic bool, started i64, last i64, now i64) bool
	ensures
		result == (ready && automatic && started > 0 && last >= 0 && now >= started
			&& (last < started || (now >= last && now - last >= 86400000)))
{
	if !ready || !automatic || started <= 0 || last < 0 || now < started { return false }
	if last < started { return true }
	if now < last { return false }
	return now - last >= 86400000
}

pub fn control_check(admitted bool, current bool, pinned bool, remote bool) bool
	ensures
		result == (admitted && current && !pinned && remote)
{
	return admitted && current && !pinned && remote
}

pub fn control_slot(in_flight int, waiting int) bool
	ensures
		result == (in_flight >= 0 && in_flight < 4 && waiting > 0)
{
	return in_flight >= 0 && in_flight < 4 && waiting > 0
}

pub fn control_observed(same_request bool, same_revision bool, same_running bool) bool
	ensures
		result == (same_request && same_revision && same_running)
{
	return same_request && same_revision && same_running
}

// 0 skip, 1 resolve the named source now, 2 use the exact checked target.
pub fn control_target(admitted bool, pinned bool, named bool, available bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (admitted && !pinned && available)
		(result == 1) == (admitted && !pinned && named && !available)
{
	if !admitted || pinned { return 0 }
	if available { return 2 }
	if named { return 1 }
	return 0
}

// 0 discard unchanged, 1 publish, 2 refuse and discard. A stale target
// must never undo an intervening installation, even at the same version.
pub fn control_update(identity bool, revision bool, generation bool, target bool, same bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (!identity || !revision || !generation || !target)
		(result == 1) == (identity && revision && generation && target && !same)
		(result == 0) == (identity && revision && generation && target && same)
{
	if !identity || !revision || !generation || !target { return 2 }
	if same { return 0 }
	return 1
}

pub fn control_reconcile(admitted bool, admin bool, current bool, pending bool, failed bool) bool
	ensures
		result == (admitted && !admin && !current && !pending && !failed)
{
	return admitted && !admin && !current && !pending && !failed
}

// Follow can remove a dropped entry or promote a pending copy locally.
pub fn control_fetch(dropped bool, installing bool, present bool) bool
	ensures
		result == (!dropped && !installing && !present)
{
	return !dropped && !installing && !present
}

pub fn control_source_retry(admitted bool, current bool, pending bool, ready bool) bool
	ensures
		result == (admitted && (!current || pending || !ready))
{
	if !admitted { return false }
	return !current || pending || !ready
}

// A failed fetch after an override was removed still has to retire the
// override. Ordinary failed transfers never start a publication.
pub fn control_follow(staged bool, unshadowed bool, abandoned bool) bool
	ensures
		result == (!abandoned && (staged || unshadowed))
{
	return !abandoned && (staged || unshadowed)
}

// Discard belongs to the caller up to submission, and then to the base.
pub fn control_discard(staged bool, handed_off bool, abandoned bool) bool
	ensures
		result == (staged && !handed_off && abandoned)
{
	return staged && !handed_off && abandoned
}

pub fn control_switch(installed bool, requested bool, offered bool, authorized bool) bool
	ensures
		result == (installed && requested && offered && authorized)
{
	return installed && requested && offered && authorized
}
