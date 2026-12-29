module contracts

fn facet_exit_final_check(open bool, active bool, closed bool) bool
	ensures
		result == (open && !active)
		!result || !active
{
	began := fixture_exit_start(open, active)
	return began && fixture_exit_retain(closed, true, began)
}

fn facet_exit_kept(kept bool, installed bool, readable bool, same bool, intact bool,
	passed bool) int
	ensures
		intact || result == 3
		!kept || installed || (readable && same) || result >= 2
		result != 0 || (intact && passed)
		result != 2 || (kept && !installed && intact)
		!intact || !passed || (kept && !installed) || result == 0
{
	changed := kept && fixture_input_changed(installed, readable, same)
	return fixture_exit_result(passed, intact, changed)
}
