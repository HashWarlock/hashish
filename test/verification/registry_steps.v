module contracts

// Winner codes are 0 (none), 1 (first owner), 2 (second owner).
fn registry_winner(version i64, a i64, b i64, old_a bool, old_b bool, failed bool, release bool) int
	requires
		version > 0 && version <= 9007199254740991
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!failed && !release && (a == version || (a > 0 && a < version && old_a)))
		(result == 2) == (result != 1 && (b == version || (b > 0 && b < version && old_b)))
		!release || result != 1
{
	first := registry_take(false, registry_version(version, a, old_a), failed || release)
	second := registry_take(first, registry_version(version, b, old_b), false)
	if second { return 2 }
	if first { return 1 }
	return 0
}

fn registry_retirement(current i64, release i64, changed bool, used bool, good bool) bool
	ensures
		!result || (good && !changed)
		!result || !used || release <= 0 || current != release
		!good || changed || current == release || result
{
	removed := registry_remove(current, release, false)
	parent := registry_keep(good, changed, removed && used)
	return registry_keep(parent, changed, removed && used)
}

// Failed computations report only once. Healing must republish even
// an equal value, unless the observer detached in the meantime.
fn live_recovery(detached bool, same bool) (first int, repeat int, healed int)
	ensures
		first == 2 && repeat == 0
		(healed == 1) == !detached
		!detached || healed == 0
{
	return live_delivery(true, true, true, false, same),
		live_delivery(true, true, true, true, same),
		live_delivery(!detached, true, false, true, same)
}

fn live_pair(first bool, second bool, disposed bool, same bool) (during int, after int)
	ensures
		during == 0
		(after == 1) == (first && second && !disposed && !same)
		(first && second) || after == 0
{
	a := live_accept(false, false, first, true, 2)
	b := live_accept(false, false, second, true, 2)
	return live_delivery(!disposed, false, false, false, false),
		live_delivery(!disposed, a && b, false, false, same)
}
