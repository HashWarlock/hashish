module contracts

// The store owns the sweep. Plugin registration changes can unblock
// notification or deletion, but cannot change the store's own code.
pub fn workspace_job_blocked(same_process bool, sweep bool, changed bool) bool
	ensures
		result == (same_process && (sweep || !changed))
		!sweep || (result == same_process)
		!result || same_process
		!changed || sweep || !result
{
	return same_process && (sweep || !changed)
}

// A cut never authorizes a sweep of a live line or of Pi. Only a leaf
// of the pending tree may be consumed. The root goes last.
pub fn workspace_clear(member bool, live bool, pi bool, children int, left int, root bool) bool
	ensures
		result == (member && !live && !pi && children == 0 && left >= 1 && left <= 128 && (root == (left == 1)))
		!result || (member && !live && !pi)
		!result || (children == 0 && left > 0)
		!result || !root || left == 1
		!result || root || left > 1
{
	return member && !live && !pi && children == 0 && left >= 1 && left <= 128 && (root == (left == 1))
}

// A cut already reported its own archive change. Sweeping archived
// descendants stores a dirty bit until the final commit. 0 none, 1
// remember, 2 tell all move readers.
pub fn workspace_archive_notice(pending bool, archived bool, root bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (root && pending)
		(result == 1) == (!root && (pending || archived))
		result == 0 || !root || pending
{
	if root { return if pending { 2 } else { 0 } }
	if pending || archived { return 1 }
	return 0
}

// A missing declaration is skipped for a broadcast. A kind's own
// retirement waits for the declaration to return. A lost authorization
// or lease always stops both. -1 stop, 0 wait, 1 skip, 2 invoke.
pub fn workspace_hook(live bool, owns bool, approved bool, broadcast bool, bound bool, present bool) int
	ensures
		result >= -1 && result <= 2
		(result == -1) == (!live || !owns || !approved)
		(result == 0) == (live && owns && approved && !broadcast && !bound)
		(result == 2) == (live && owns && approved && bound && present)
		result != 1 || (live && owns && approved && (broadcast || bound))
{
	if !live || !owns || !approved { return -1 }
	if !bound && !broadcast { return 0 }
	if bound && present { return 2 }
	return 1
}
