module contracts

// 0 reject, 1 use the approved cached implementation, 2 join the
// matching build, 3 own a new build. No failed build is reusable.
pub fn fixture_facet_start(open bool, approved bool, same bool, cached bool, pending bool) int
	ensures
		result >= 0 && result <= 3
		(result > 0) == (open && approved && same)
		(result == 1) == (open && approved && same && cached)
		(result == 2) == (open && approved && same && !cached && pending)
		(result == 3) == (open && approved && same && !cached && !pending)
{
	if !open || !approved || !same { return 0 }
	if cached { return 1 }
	if pending { return 2 }
	return 3
}

pub fn fixture_facet_release(open bool, approved bool, same bool, valid bool, worker bool,
	factory bool) bool
	ensures
		result == (open && approved && same && valid && worker == factory)
		!result || (same && valid)
		!worker || !result || factory
		!result || open
{
	if !open || !approved || !same || !valid { return false }
	return worker == factory
}
