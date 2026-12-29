module contracts

fn picker_reverse_tie(first i64, second i64, known bool) bool
	ensures
		!result
{
	left := picker_prior(false, false, known, known, first, second, false)
	right := picker_prior(false, false, known, known, second, first, true)
	return left == right
}

fn picker_active_before_recent(used bool, other bool, first i64, second i64, near bool) bool
	ensures
		result
{
	return picker_prior(true, false, used, other, first, second, near)
}

fn picker_account_change(label bool, unchanged bool) bool
	ensures
		!result
{
	return picker_keep(true, false, label, unchanged)
}

fn picker_failed_term(prefix bool, account bool, next bool) int
	ensures
		result == 2
{
	first := picker_term(false, false, false, false)
	second := picker_term(next, false, false, false)
	return picker_rank(first != 0 && second != 0, prefix, account)
}

fn picker_swapped_fallback(has_name bool, has_id bool, flip bool) int
	ensures
		(result == 2) == (flip && !has_name && !has_id)
		(result > 0) == (has_name || has_id || flip)
{
	return picker_term(false, has_name, has_id, flip)
}
