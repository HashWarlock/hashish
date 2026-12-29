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
