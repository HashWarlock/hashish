module contracts

fn thing_record_undo(row bool, archived bool, making bool, abandoned bool, current bool) bool
	ensures
		!abandoned || !result
		current || !result
		!result || (row && !archived) || (!row && making)
{
	eligible := thing_record_eligible(row, archived, making)
	action := thing_record_action(2, eligible, true, true, false)
	return thing_record_publish(action, true, current, !abandoned, true)
}

fn thing_record_promote(allowed bool, exact bool, present bool, committed bool, eligible bool) bool
	ensures
		result == (allowed && exact && present && !committed && eligible)
{
	action := thing_record_action(2, eligible, present, exact, committed)
	return thing_record_publish(action, true, true, true, allowed)
}

fn thing_record_clear(pending bool, committed bool, exact bool) bool
	ensures
		result == (exact && committed != pending)
{
	command := if pending { 3 } else { 4 }
	action := thing_record_action(command, false, true, exact, committed)
	return action == 4 && thing_record_visible(true, exact, committed, pending)
}

fn thing_record_recover(exact bool, pending bool) bool
	ensures
		result == exact
{
	view := thing_record_visible(true, exact, !pending, true)
	bound := thing_record_visible(true, exact, !pending, false)
	return view || bound
}
