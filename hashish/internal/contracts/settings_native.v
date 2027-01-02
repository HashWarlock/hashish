module contracts

// A pathname can be reused while a monitor still holds the old vnode.
// File length is deliberately absent. An in-place edit does not move it.
pub fn settings_same_object(device u64, inode u64, current_device u64, current_inode u64) bool
	ensures
		result == (inode != 0 && device == current_device && inode == current_inode)
		!result || current_inode != 0
		(device == current_device && inode == current_inode) || !result
{
	return inode != 0 && device == current_device && inode == current_inode
}

// A name-free notification calls for comparison. A Linux self-rename
// is removal even if the old inode has already been reused. A stale
// owner never acts. -1 failed, 0 ignored, 1 compare, 2 retrace.
pub fn settings_event(active bool, allowed bool, gone bool, same bool,
	failed bool, known bool, wanted bool) int
	ensures
		result >= -1 && result <= 2
		(result == -1) == (active && (!allowed || (!gone && same && failed)))
		(result == 2) == (active && allowed && (gone || !same))
		(result == 1) == (active && allowed && !gone && same && !failed && (!known || wanted))
		active || result == 0
{
	if !active { return 0 }
	if !allowed { return -1 }
	if gone || !same { return 2 }
	if failed { return -1 }
	if !known || wanted { return 1 }
	return 0
}

// Clamp a host wait to the remaining quiet period. No activity means
// the caller may wait its whole budget on the OS notification handles.
pub fn settings_wait(budget int, since i64, now i64, immediate bool) int
	ensures
		(result == -1) == (budget < 0 || budget > 1000 || now < 0 || since < -1 || since > now)
		result == -1 || (result >= 0 && result <= budget)
		!immediate || result <= 0
		!(result > 0 && since >= 0) || (now - since < 500 && result <= 500 - (now - since))
		!(result >= 0 && !immediate && since == -1) || result == budget
{
	if budget < 0 || budget > 1000 || now < 0 || since < -1 || since > now { return -1 }
	if immediate { return 0 }
	if since < 0 { return budget }
	elapsed := now - since
	if elapsed >= 500 { return 0 }
	left := 500 - int(elapsed)
	if left < budget { return left }
	return budget
}

// A grant check before a wait cannot authorize work after an intervening
// revocation or a changed set of names. The same applies after a read.
pub fn settings_binding(before i64, after i64, names_match bool, approved bool, closed bool) bool
	ensures
		result == (before > 0 && before == after && names_match && approved && !closed)
		!result || (after > 0 && approved)
{
	return before > 0 && before == after && names_match && approved && !closed
}

// Darwin arms each regular file once. Any signal, including a rename
// or error, closes its old handle and requests a comparison.
pub fn settings_file_event(active bool, allowed bool, changed bool, gone bool, failed bool) int
	ensures
		result >= -1 && result <= 1
		(result == -1) == (active && !allowed)
		(result == 1) == (active && allowed && (changed || gone || failed))
{
	if !active { return 0 }
	if !allowed { return -1 }
	if changed || gone || failed { return 1 }
	return 0
}

// Registry coverage requires both independent grants and two live
// handles. The initial arm and a signal each schedule one read.
pub fn settings_registry_signal(user bool, system bool, handles int,
	first bool, changed bool, active bool) int
	ensures
		result >= -1 && result <= 1
		(result == -1) == (active && (!user || !system || handles != 2))
		(result == 1) == (active && user && system && handles == 2 && (first || changed))
		active || result == 0
{
	if !active { return 0 }
	if !user || !system || handles != 2 { return -1 }
	if first || changed { return 1 }
	return 0
}
