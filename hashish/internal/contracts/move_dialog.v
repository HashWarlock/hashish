module contracts

// MoveDialog and useMoveRead, Pi Things. See docs/vroom/PI-LICENSE.
// 0 hidden, 1 disabled, 2 enter the level, 3 pick the destination.
// A path through an inert container confers no placement permission.
pub fn dialog_row(workspace bool, leaf bool, moving bool, present bool, refused bool, current bool, frozen bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (workspace && leaf)
		(result == 2) == (!leaf && !frozen && (!workspace || !moving))
		(result == 3) == (!workspace && leaf && present && !refused && !current && !frozen)
		result != 3 || !workspace
		!workspace || !moving || result <= 1
		!frozen || result <= 1
{
	if workspace && leaf { return 0 }
	if frozen || (workspace && moving) { return 1 }
	if !leaf { return 2 }
	if !present || refused || current { return 1 }
	return 3
}

pub fn dialog_here(workspace bool, can_move bool, same bool, moving bool, frozen bool) bool
	ensures
		result == (can_move && !same && (!workspace || !moving) && !frozen)
{
	if frozen || !can_move || same { return false }
	return !workspace || !moving
}

// Every new selection has a new identity, even after returning to the
// same workspace. A report update alone never resets checked options.
pub fn dialog_reset(level_changed bool, choice_changed bool, registry_changed bool) bool
	ensures
		result == (level_changed || choice_changed || registry_changed)
{
	return level_changed || choice_changed || registry_changed
}

pub fn dialog_offer(workspace bool, chosen bool, offered bool, matching bool, stopped bool) bool
	ensures
		result == (workspace && chosen && !offered && matching && !stopped)
{
	return workspace && chosen && !offered && matching && !stopped
}

pub fn dialog_reply(live bool, active int, answer int, cancelled bool, stale bool) bool
	ensures
		result == (live && answer > 0 && active == answer && !cancelled && !stale)
		!result || active == answer
{
	if cancelled || stale || !live { return false }
	return answer > 0 && active == answer
}

// Never substitute a missing report for a report with zero losses. A
// thing has no report. Its destination can require a higher role.
pub fn dialog_ready(workspace bool, selected bool, visible bool, allowed bool, complete bool, offered bool, needs bool, busy bool, moved bool) bool
	ensures
		!result || (selected && visible && allowed && complete && !busy && !moved)
		!result || !workspace || offered
		!result || workspace || !needs
		result == (selected && visible && allowed && complete && !busy && !moved && ((workspace && offered) || (!workspace && !needs)))
{
	if !selected || !visible || !allowed || !complete || busy || moved { return false }
	return if workspace { offered } else { !needs }
}

pub fn dialog_submit(ready bool, unchanged bool, current bool, pending bool, moved bool) bool
	ensures
		result == (ready && unchanged && current && !pending && !moved)
{
	return ready && unchanged && current && !pending && !moved
}

// Only the move may be retried. Stop the ordered list at its first error.
pub fn dialog_step(moved bool, selected bool, active bool, failed bool) bool
	ensures
		result == (moved && selected && active && !failed)
{
	return moved && selected && active && !failed
}

// 0 dropped, 1 retry, 2 committed with incomplete follow-up, 3 done.
pub fn dialog_finish(active bool, moved bool, failed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !active
		(result == 1) == (active && !moved)
		(result == 2) == (active && moved && failed)
		(result == 3) == (active && moved && !failed)
		result != 1 || !moved
{
	if !active { return 0 }
	if !moved { return 1 }
	return if failed { 2 } else { 3 }
}

// Reader callbacks for references can trigger more directory changes.
// Coalesce a burst into one additional read and ignore an obsolete error.
pub fn dialog_again(changed bool, selected bool, live bool, attempts int) bool
	ensures
		result == (changed && selected && live && attempts >= 0 && attempts < 3)
{
	return changed && selected && live && attempts >= 0 && attempts < 3
}
