module contracts

fn tour_retry(owner bool, approved bool, same bool, known bool, active bool) bool
	ensures
		result
{
	allowed := tour_admit(owner, approved, same, true)
	first := tour_open(allowed, false, false, false)
	second := tour_open(allowed, first == 2, known, active)
	return (second == 2) == (owner && approved && same && known && !active)
		&& (second == 1) == (owner && approved && same && known && active)
}

fn tour_gate_waits(model int) bool
	ensures
		result
{
	return tour_gate(0, model) == 0 && (tour_gate(2, model) == 2) == (model == 2)
}
