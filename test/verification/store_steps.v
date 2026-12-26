module contracts

// A two-commit replay is atomic even if the second commit regresses the
// allocator, skips a sequence, or the underlying Chord commit fails.
fn store_pair(head i64, a i64, b i64, floor i64, x i64, y i64, committed bool) i64
	requires
		head >= 0 && head <= 65536
	ensures
		result == head || result == head + 2
		result == head || (a == head + 1 && b == a + 1 && floor <= x && x <= y
			&& committed && b <= 65536)
		!committed || head > 65534 || floor < 2 || x < floor || y < x || y > 9007199254740991
			|| a != head + 1 || b != head + 2 || result == b
{
	if !store_successor(head, a, floor, x, head == 0) { return head }
	count := if store_successor(a, b, x, y, false) { 2 } else { 1 }
	return head + i64(store_visible(true, 2, count, committed))
}

fn store_roles(replica bool, closed bool, writable bool, head i64, expected i64) (source bool, replay bool)
	ensures
		!(source && replay)
		!source || (!replica && head == expected && head > 0)
		!replay || (replica && head == expected && head >= 0)
		(!closed && writable) || (!source && !replay)
{
	return store_publish(closed, writable, replica, false, head, expected),
		store_publish(closed, writable, replica, true, head, expected)
}
