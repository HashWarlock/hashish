module contracts

fn fixture_facet_cancelled(open bool, approved bool, same bool) bool
	ensures
		!result
{
	owns := fixture_facet_start(open, approved, same, false, false) == 3
	return fixture_facet_release(false, approved, same, owns, true, true)
}

fn fixture_facet_drift(cached bool, busy bool, approved bool) int
	ensures
		result == 0
{
	return fixture_facet_start(true, approved, false, cached, busy)
}

fn fixture_facet_retry(completed bool, valid bool, worker bool, factory bool) int
	ensures
		(result == 1) == (completed && valid && worker == factory)
		(result == 3) == (!completed || !valid || worker != factory)
		result == 1 || result == 3
{
	accepted := fixture_facet_release(true, true, completed, valid, worker, factory)
	return fixture_facet_start(true, true, true, accepted, false)
}

fn fixture_facet_owner(busy bool, approved bool, same bool) int
	ensures
		result == 0 || result == 2 || result == 3
		(result == 2) == (busy && approved && same)
		(result == 3) == (!busy && approved && same)
{
	first := fixture_facet_start(true, approved, same, false, false)
	return fixture_facet_start(true, approved, same, false, busy && first == 3)
}

fn fixture_two_inputs(count int, left int, asset int, source int, utf8 bool) int
	ensures
		result == -1 || (result >= 0 && result <= left)
		result < 0 || (utf8 && count >= 0 && count <= 510)
		result < 0 || result + asset + source == left
{
	first := fixture_input_budget(count, left, asset, false, false)
	if first < 0 { return -1 }
	return fixture_input_budget(count + 1, first, source, true, utf8)
}

fn fixture_missing_kept_input(open bool, approved bool, valid bool, worker bool, factory bool) bool
	ensures
		result == (open && approved && valid && worker == factory)
{
	kept := fixture_facet_release(open, approved, true, valid, worker, factory)
	return kept && fixture_input_changed(false, false, true)
}
