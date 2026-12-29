module contracts

// Decisions shared by the worker and the server for streamed backups.
pub fn backup_range(after i64, to i64, copy_ok bool) bool
	ensures
		result == (after >= 0 && to > after && to <= 9007199254740991 && copy_ok)
		!result || to > after
{
	return after >= 0 && to > after && to <= 9007199254740991 && copy_ok
}

pub fn backup_scope(known bool, own bool, named bool, copy_ok bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (known && own)
		(result == 2) == (known && !own && named && copy_ok)
		result == 0 || known
{
	if !known { return 0 }
	if own { return 1 }
	if named && copy_ok { return 2 }
	return 0
}

// Select the next bounded slice before reading or copying bytes.
pub fn upload_take(pending int, part int) int
	ensures
		result >= 0 && result <= 1048576
		(result > 0) == (pending >= 0 && pending < 1048576 && part > 0)
		result == 0 || (pending + result <= 1048576 && result <= part)
		result == 0 || (pending + result == 1048576 || result == part)
{
	if pending < 0 || pending >= 1048576 || part <= 0 { return 0 }
	space := 1048576 - pending
	return if part < space { part } else { space }
}

// Distinguish missing or locked sessions from a missing target.
pub fn upload_permission(enabled bool, unlocked bool, exists bool, target bool, current bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!enabled || !unlocked || !current)
		(result == 1) == (enabled && unlocked && current && !exists)
		(result == 2) == (enabled && unlocked && current && exists && !target)
		(result == 3) == (enabled && unlocked && current && exists && target)
{
	if !enabled || !unlocked || !current { return 0 }
	if !exists { return 1 }
	if !target { return 2 }
	return 3
}

pub fn upload_expired(last i64, now i64, idle int) bool
	ensures
		result == (last < 0 || now < last || idle < 1 || idle > 60000 || now - last >= idle)
		result || now >= last
{
	if last < 0 || now < last || idle < 1 || idle > 60000 { return true }
	return now - last >= idle
}

// A stale handle cannot invalidate a newer transfer. An inactive or
// expired transfer must be retired, never acknowledged as a successful write.
pub fn upload_action(attached bool, matching bool, allowed bool, expired bool, size int) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (attached && matching && allowed && !expired && size >= 0 && size <= 1048576)
		(result == 1) == (attached && matching && (!allowed || expired))
		result == 0 || (matching && attached)
{
	if !attached || !matching { return 0 }
	if expired || !allowed { return 1 }
	if size < 0 || size > 1048576 { return 0 }
	return 2
}

pub fn upload_publish(allowed bool, intact bool, complete bool, prior bool) bool
	ensures
		result == (allowed && intact && complete && !prior)
		!result || allowed
		!result || !prior
{
	return allowed && intact && complete && !prior
}

pub fn upload_admit(worker bool, signed_user bool, named bool, empty bool) bool
	ensures
		result == (worker && !signed_user && named && empty)
		!result || worker
		!result || !signed_user
{
	return worker && !signed_user && named && empty
}

// No upload ID is required to open a slot or to describe a copy.
// Only append uses a byte segment. Finish and abort must own the handle.
pub fn upload_member(method int, segmented bool, owned bool) bool
	ensures
		result == (((method == 1 || method == 2) && !segmented)
			|| (method == 3 && segmented && owned)
			|| ((method == 4 || method == 5) && !segmented && owned))
		!result || (method >= 1 && method <= 5)
		!result || method < 3 || owned
		!result || (segmented == (method == 3))
{
	if method == 1 || method == 2 { return !segmented }
	if !owned { return false }
	if method == 3 { return segmented }
	return (method == 4 || method == 5) && !segmented
}
