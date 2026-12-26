module contracts

fn persistence_recreate(old i64, next i64) (accepted bool, stale bool)
	requires
		old >= 2 && old < next && next < 9007199254740991
	ensures
		accepted && !stale
{
	action := persistence_action(1, true, true, 0, 2)
	limit := persistence_allocate(next, 1)
	return action == 4 && limit > next && persistence_match(next, 1, next, 1),
		persistence_match(next, 1, old, 1)
}

fn persistence_compete(head i64, committed bool) (first i64, retry i64)
	requires
		head >= 0 && head < 9007199254740991
	ensures
		first == head + 1
		(retry == 0) == committed
		committed || retry == first
{
	next := persistence_sequence(true, head, head, 1)
	if committed { return next, persistence_sequence(true, next, head, 1) }
	return next, persistence_sequence(true, head, head, 1)
}

fn persistence_checkpoint(period int) (before int, at int, after int)
	requires
		period > 0 && period <= 64
	ensures
		before == 5 && at == 6 && after == 5
{
	return persistence_action(1, false, true, period - 1, period),
		persistence_action(2, false, true, period, period),
		persistence_action(3, false, true, 0, period)
}

fn persistence_chain(head i64, base i64, change i64, correct bool) bool
	ensures
		result == (base > 0 && base < change && change <= head && head <= 9007199254740991 && correct)
{
	return persistence_part(true, true, true, 0, base, head)
		&& persistence_part(false, false, correct, base, change, head)
}
