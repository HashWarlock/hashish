module contracts

// 0 means ascending, 1 descending. A legacy cursor without a stored
// direction resumes in the collection default. A fresh scan can override it.
pub fn jsonl_scan_direction(requested int, stored int, continuing bool, fallback int) int
	requires
		requested >= -1 && requested <= 1
		stored >= -1 && stored <= 1
		fallback == 0 || fallback == 1
	ensures
		result >= -1 && result <= 1
		!(!continuing && requested >= 0) || (result == requested)
		!(!continuing && requested < 0) || (result == fallback)
		!(continuing && stored >= 0 && (requested < 0 || requested == stored)) || (result == stored)
		!(continuing && stored < 0 && (requested < 0 || requested == fallback)) || (result == fallback)
		(result < 0) == (continuing && requested >= 0 && ((stored >= 0 && requested != stored) || (stored < 0 && requested != fallback)))
{
	if !continuing {
		if requested >= 0 { return requested }
		return fallback
	}
	mut direction := stored
	if stored < 0 { direction = fallback }
	if requested >= 0 && requested != direction { return -1 }
	return direction
}

// Strict comparison keeps cursor values exclusive, including at either
// endpoint of the safe integer range. Query bounds remain inclusive.
pub fn jsonl_in_page(id i64, after i64, descending bool, low i64, high i64) bool
	ensures
		result == (id >= low && id <= high && ((descending && id < after) || (!descending && id > after)))
{
	if id < low || id > high { return false }
	if descending { return id < after }
	return id > after
}

// Every fork may shorten, but never extend, an inherited history.
pub fn jsonl_parent_bound(upper i64, fork i64) i64
	ensures
		result <= upper && result <= fork
		result == upper || result == fork
{
	if fork < upper { return fork }
	return upper
}
