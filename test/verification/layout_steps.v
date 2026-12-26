module contracts

// Concurrent users start at the same revision. A fresh read is required
// after the other edit commits. An exhausted target cannot wrap to zero.
fn layout_competing_edits(base int) (first int, stale int, refreshed int)
	requires
		base >= 0 && base < 2147483647
	ensures
		first == base + 1
		stale == -1
		(base == 2147483646 && refreshed == 0) || (base < 2147483646 && refreshed == base + 2)
{
	saved := layout_next(base, base)
	return saved, layout_next(saved, base), layout_next(saved, saved)
}

// A disconnect followed by a reconnect restores the visible edge, but
// neither older view can remove it. The same argument covers a moved card
// returning to its original coordinates.
fn layout_recreated_pair(base int) (prior int, removed int, latest int)
	requires
		base >= 1 && base < 2147483645
	ensures
		prior == -1
		removed == -1
		latest == base + 3
{
	off := layout_next(base, base)
	on := layout_next(off, off)
	return layout_next(on, base), layout_next(on, off), layout_next(on, on)
}

// Different keys have independent clocks, even if their revisions match.
fn layout_independent_edits(a int, b int) (first int, other int, retry int)
	requires
		a >= 0 && a < 2147483647 && b >= 0 && b < 2147483647
	ensures
		first == a + 1
		other == b + 1
		retry == -1
{
	saved := layout_next(a, a)
	return saved, layout_next(b, b), layout_next(saved, a)
}
