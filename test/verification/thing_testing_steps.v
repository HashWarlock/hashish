module contracts

fn fixture_things_rebind(failed bool, stopped bool, cancelled bool) bool
	ensures
		result == (failed && !stopped && !cancelled)
{
	old := fixture_things_bound(true, true, true, false, !failed)
	next := fixture_things_bound(!stopped, true, true, cancelled, true)
	return !old && next
}

fn fixture_things_finish(stopped bool, cancelled bool, count int) bool
	ensures
		result == (!stopped && !cancelled && count >= 0 && count <= 100)
{
	first := fixture_thing_page(true, false, false, 100, 1, 200, true, false)
	second := fixture_thing_page(!stopped, cancelled, false, count, 2, 400, false, false)
	return first == 2 && second == 1
}

fn fixture_things_repeated(count int, pages int) bool
	ensures
		result
{
	return fixture_thing_page(true, false, false, count, pages, 200, true, true) == 0
}

fn fixture_share_revoke(enabled bool, known bool, role bool) bool
	ensures
		result
{
	before := fixture_share_action(true, known, role, true, 2, enabled)
	retry := fixture_share_action(false, known, role, true, 2, !enabled)
	return retry == 0 && ((known && role && ((enabled && before == 3) || (!enabled && before == 2)))
		|| ((!known || !role) && before == 0))
}

fn fixture_place_retry(editor bool, length int, count int, changed bool, revoked bool) bool
	ensures
		result
{
	made := fixture_make_place(true, editor, length, false, false, count)
	replay := fixture_make_place(true, editor && !revoked, length, true, !changed, count)
	return made != 2 || (replay != 2 && ((replay == 1) == (!changed && !revoked)))
}
