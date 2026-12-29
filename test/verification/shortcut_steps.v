module contracts

fn shortcut_pair_step(first_blocked bool, second_blocked bool, elapsed i64) bool
	ensures
		result == (!first_blocked && !second_blocked && elapsed >= 0 && elapsed <= 1000)
{
	first := shortcut_record(first_blocked, false, false, false, false, false, false, 0)
	second := shortcut_record(second_blocked, false, false, false, true, false, first == 3, elapsed)
	return second == 4 && shortcut_match(2, first == 3, second == 4, 2, elapsed,
		first_blocked || second_blocked)
}

fn shortcut_ignored_step(tab bool, composing bool, pending bool, elapsed i64) bool
	ensures
		(!tab && !composing) || !result
{
	capture := shortcut_record(composing, tab, false, false, false, false, pending, elapsed)
	return capture > 0 || shortcut_match(2, true, true, 2, elapsed, tab || composing)
}
