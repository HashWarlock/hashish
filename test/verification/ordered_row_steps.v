module contracts

fn ordered_merge_progress(i int, n int, j int, m int, same bool, equal bool, earlier bool) bool
	requires
		i >= 0 && i <= n
		j >= 0 && j <= m
	ensures
		result == (i < n || j < m)
{
	step := ordered_step(i < n, j < m, same, equal, earlier)
	left := ordered_cursor(i, n, step, true)
	right := ordered_cursor(j, m, step, false)
	return left > i || right > j
}

fn ordered_keep_offset(i int, n int, earlier bool) int
	requires
		i >= 0 && i < n
	ensures
		result > i && result <= n
{
	mode := ordered_step(true, true, true, true, earlier)
	return ordered_cursor(i, n, mode, false)
}

fn ordered_delete_at(j int, m int) int
	ensures
		result == j
{
	mode := ordered_step(true, true, false, false, true)
	return ordered_cursor(j, m, mode, false)
}

fn ordered_insert_at(i int, n int) int
	ensures
		result == i
{
	mode := ordered_step(true, true, false, false, false)
	return ordered_cursor(i, n, mode, true)
}

fn ordered_heal_unchanged(fresh bool, earlier_failure bool, bounded bool) int
	ensures
		result == 2
{
	lost := ordered_frame(true, fresh, earlier_failure, false, bounded)
	return ordered_frame(false, false, lost == 1, false, bounded)
}

fn ordered_ordinary_update(changed bool, bounded bool) int
	ensures
		!changed || result == 2 || result == 3
		changed || result == 0
		(result == 3) == (bounded && changed)
{
	healed := ordered_frame(false, false, true, true, true)
	return ordered_frame(false, false, healed == 1, changed, bounded)
}
