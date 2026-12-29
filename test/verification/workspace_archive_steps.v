module contracts

fn planned_archive(eligible bool, direct bool, above bool, nearest bool, hidden bool, archive bool, making bool) int
	ensures
		result >= 0 && result <= 5
		(result == 0) == (!eligible || !above || (archive && !direct))
		(result == 1) == (eligible && above && archive == hidden && (!archive || direct))
		(result == 2) == (eligible && above && direct && archive && !hidden && !making)
		(result == 3) == (eligible && above && nearest && !archive && hidden)
		(result == 4) == (eligible && above && !nearest && !archive && hidden)
		(result == 5) == (eligible && above && direct && archive && !hidden && making)
{
	choice := item_archive(eligible, direct, above, nearest, hidden, archive)
	return archive_action(choice, eligible && above && !archive, making)
}

fn committed_make_then_archive(origin bool, current bool, active bool, same bool, cancelled bool, ok bool) int
	ensures
		result == 2 || result == 5
		(!origin && !current) || result != 2 || (active && same && !cancelled && ok)
		(!origin && !current) || ok || result == 5
{
	done := made_settle(active, same, cancelled, ok)
	hold := archive_held(done != 2, origin, current)
	return planned_archive(true, true, true, true, false, true, hold)
}

fn crash_in_made(visible bool, busy bool, origin bool, current bool) bool
	ensures
		result == (visible && !busy && (origin || current))
{
	start := made_claim(visible, true, busy, false)
	late := made_settle(false, true, false, true)
	after := made_claim(visible, late != 2, false, false)
	return start && after && archive_held(late != 2, origin, current)
}

fn queued_workspace_cut(known bool, root bool, same_edge bool, initial int, latest int, worker bool) bool
	ensures
		!result || (known && !root && same_edge && initial >= 3 && latest >= 3)
{
	before := workspace_right(initial, worker, 3)
	turn := workspace_right(latest, worker, 3)
	return before && turn && workspace_cut(known, root, true, same_edge)
}

fn archive_after_cut(direct bool, making bool) int
	ensures
		result == 0
{
	cut := workspace_cut(true, false, true, true)
	return planned_archive(!cut, direct, true, true, false, true, making)
}

fn archive_repeated(first bool, making bool, later bool) int
	ensures
		!first || making || result == 1
		first || result == 0
{
	step := planned_archive(true, first, true, true, false, true, making)
	return planned_archive(true, first, true, true, step == 2, true, later)
}

fn nearest_restore_only(above bool, nearest bool, making bool, same_stamp bool) bool
	ensures
		result == (above && nearest && same_stamp)
{
	step := planned_archive(true, false, above, nearest, true, false, making)
	stamp := if same_stamp { i64(1) } else { i64(2) }
	return step == 3 && item_restore(false, true, stamp, 1)
}

fn failed_made_attempts(active bool, cancelled bool, prior int) int
	ensures
		!active || cancelled || prior < 0 || prior > 2147483647 || result >= prior
		(active && !cancelled) || result == prior
{
	if made_settle(active, true, cancelled, false) == 1 { return made_failure_count(prior) }
	return prior
}

fn independent_archives(last i64, now i64, next i64) bool
	ensures
		!result
{
	outer := archive_stamp(last, now)
	inner := archive_stamp(outer, next)
	return item_restore(false, true, outer, inner)
}
