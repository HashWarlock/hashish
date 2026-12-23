module contracts

// A replay of an admitted request always returns its original revision,
// even when another writer has advanced the object. An ID collision is
// never a new commit. A fresh commit must match the head and fit in int.
pub fn chord_commit(expected int, head int, prior int, same bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (prior == 0 && expected == head && head >= 0 && head < 2147483647)
		(result == 2) == (prior > 0 && prior <= head && same)
{
	if prior > 0 && prior <= head && same { return 2 }
	if prior == 0 && expected == head && head >= 0 && head < 2147483647 { return 1 }
	return 0
}

pub fn chord_watch(since int, head int, limit int) bool
	ensures
		result == (0 <= since && since <= head && limit > 0 && limit <= 100)
{
	return since >= 0 && since <= head && limit > 0 && limit <= 100
}

// Bound the bytes returned without ever splitting a commit. Every valid
// commit fits on an otherwise empty page.
pub fn chord_page(used int, size int) bool
	ensures
		result == (used >= 0 && size > 0 && size <= 1048576 && used <= 4194304 - size)
		!result || (used <= 4194303 && used + size <= 4194304)
		used != 0 || size <= 0 || size > 1048576 || result
{
	if used < 0 || size <= 0 || size > 1048576 { return false }
	return used <= 4194304 - size
}

// The live and retired heads are disjoint subsets of committed versions.
// A positive record count implies a positive, scoped byte count.
pub fn chord_counts(objects i64, commits i64, versions i64, stored i64, live i64, size i64, retired i64) bool
	ensures
		result == (objects >= 0 && objects <= commits && commits <= versions && versions <= stored
			&& live >= 0 && live <= versions && live <= size && size <= stored
			&& retired >= 0 && retired <= versions - live
			&& (objects > 0 || stored == 0) && (live > 0 || size == 0))
{
	if objects < 0 || objects > commits || commits > versions || versions > stored { return false }
	if live < 0 || live > versions || live > size || size > stored { return false }
	return retired >= 0 && retired <= versions - live
		&& (objects > 0 || stored == 0) && (live > 0 || size == 0)
}
