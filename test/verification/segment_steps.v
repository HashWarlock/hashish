module contracts

fn segment_write_step(units int, length int, code int) bool
	ensures
		!result || (units > 0 && units <= 524288 && code <= 0)
		!result || (length > 0 && length <= 1572864)
{
	return segment_written(code, length, segment_capacity(units))
}

fn segment_walk_step(first int, last int, length int, split bool) bool
	ensures
		!result || (first > 0 && first < last && last == length && !split)
		result == (first > 0 && first < last && last == length && length <= 1572864 && !split)
{
	if segment_step(0, first, length, 0, split) != 1 { return false }
	if segment_step(first, last, length, 200, false) != 2 { return false }
	return segment_step(last, -1, length, 0, false) == 0
}

fn segment_early_end_step(first int, length int, status int) bool
	ensures
		!result || first == length
		!result || (first > 0 && status >= 100 && status < 500)
{
	if segment_step(0, first, length, status, false) != 2 { return false }
	return segment_step(first, -1, length, 0, false) == 0
}

fn segment_repeat_step(count int) bool
	ensures
		result == (count >= 0 && count < 256)
{
	if segment_term(count, false) != 1 { return false }
	return segment_term(count + 1, true) == 0
}

fn segment_overflow_step(known bool) int
	ensures
		(result == -1) == !known
		(result == 0) == known
{
	n := segment_term(255, false)
	return segment_term(255 + n, known)
}
