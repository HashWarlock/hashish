module contracts

fn composite_reload_during_prepare(live bool, restored bool, same_room bool, same_items bool) bool
	ensures
		!result || (live && !restored && same_room && same_items)
{
	ok := composite_current(live, restored, same_room, same_items, true, true, true, true)
	return composite_publish(composite_phase(false, true, true), true, ok == 0, true) == 2
}

fn composite_removed_parent(room bool, item bool, notify bool) int
	ensures
		result == 0
{
	ok := composite_current(true, false, room, item, false, true, true, true)
	return composite_publish(composite_phase(true, true, true), true, ok == 0, notify)
}

fn composite_one_commit(setup bool, notify bool) int
	ensures
		(result == 2) == notify
		(result == 1) == !notify
{
	return composite_publish(composite_phase(true, setup, false), false, true, notify)
}

fn composite_no_orphan(workspace bool, clean bool, notify bool) bool
	ensures
		result == (workspace && !clean)
{
	phase := composite_phase(workspace, true, clean)
	return composite_publish(phase, false, true, notify) > 0
}

fn composite_admin_grant(plugin bool, person bool, present bool, parent bool, same bool) bool
	ensures
		!result || (person && !plugin && present && parent && same)
		!plugin || !result
{
	actor := composite_maker(plugin, person, present)
	ok := composite_current(true, false, same, true, parent, true, true, true)
	return actor == 2 && composite_publish(1, false, ok == 0, false) == 1
}

fn composite_prepared_without_start(workspace bool, cleanup bool) int
	ensures
		result != 2
		(workspace && !cleanup) || result == 1
{
	phase := composite_phase(workspace, true, cleanup)
	return composite_cleanup(phase == 2, false, false)
}

fn composite_replaced(before u64, after u64, installed bool, prepared bool) int
	ensures
		before == after || result != 0
		result != 2 || prepared
		result != 0 || installed
{
	ok := composite_binding(before, after, installed)
	return composite_cleanup(true, prepared, ok)
}

fn composite_revoked_after_setup(held bool, same bool) int
	ensures
		result != 0
		!held || !same || result == 3
{
	access := composite_access(true, same, held, false)
	if access != 0 { return access }
	return composite_access(true, same, false, true)
}

fn composite_hook_lost(pinned u64, current u64, held bool, allowed bool, journal bool) int
	ensures
		pinned == current || result == 0
		result == 0 || (held && allowed && journal)
{
	same := composite_binding(pinned, current, true)
	turn := composite_current(true, false, same, true, true, true, true, true)
	allowed_now := composite_access(true, held, allowed, true)
	return composite_publish(2, journal, turn == 0 && allowed_now == 0, true)
}
