module main

// The editor uses UTF-16 offsets. A file chip occupies precisely one unit.
// Returning the caret also bounds both ranges copied by splice.
fn prompt_cut(length int, first int, last int, added int) int
// verify 	ensures
// verify 		result == -1 || (result >= first && result <= 4096)
// verify 		(result != -1) == (length >= 0 && length <= 4096 && first >= 0 && first <= last
// verify 			&& last <= length && added >= 0 && added <= 4096 && first + added + (length - last) <= 4096)
// verify 		result == -1 || (result == first + added && result + (length - last) <= 4096)
{
	if length < 0 || length > 4096 || first < 0 || first > last || last > length
		|| added < 0 || added > 4096 { return -1 }
	if first + added + (length - last) > 4096 { return -1 }
	return first + added
}

// A retained unit comes from the prefix or suffix, never the removed
// interval. Negative results select inserted text (-1) or reject (-2).
fn prompt_origin(at int, first int, last int, caret int, length int) int
// verify 	ensures
// verify 		result >= -2 && result < 4096
// verify 		result < 0 || (result < length && (result < first || result >= last))
// verify 		result == -2 || ((result == -1) == (at >= first && at < caret))
// verify 		result == -2 || at >= first || result == at
// verify 		result == -2 || at < caret || result == last + (at - caret)
// verify 		(result != -2) == (at >= 0 && at < 4096 && first >= 0 && first <= last && last <= length
// verify 			&& length <= 4096 && caret >= first && caret <= 4096 && at < caret + (length - last))
{
	if at < 0 || at >= 4096 || first < 0 || first > last || last > length || length > 4096
		|| caret < first || caret > 4096 || at >= caret + (length - last) { return -2 }
	if at < first { return at }
	if at < caret { return -1 }
	return last + (at - caret)
}

// IME and the open picker own their keys. Alt+Enter queues only
// when the user has already selected a particular follow-up task.
pub fn prompt_key(enter bool, blocked bool, modified bool, shift bool, repeat bool, touch bool,
	alt bool, follow_up bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 3
// verify 		(result == 0) == (!enter || blocked)
// verify 		(result == 1) == (enter && !blocked && (modified || repeat || (alt && (!follow_up || shift))))
// verify 		(result == 2) == (enter && !blocked && !modified && !repeat && !alt && (shift || touch))
// verify 		(result == 3) == (enter && !blocked && !modified && !repeat && !shift
// verify 			&& ((!alt && !touch) || (alt && follow_up)))
{
	if !enter || blocked { return 0 }
	if modified || repeat || (alt && (!follow_up || shift)) { return 1 }
	if alt { return 3 }
	if shift || touch { return 2 }
	return 3
}

// A collapsed Backspace reverts a single adjacent mention to its
// literal label. An explicit range deletion always removes the range.
pub fn prompt_revert(backspace bool, cursor int, end int, chip_at int) bool
// verify 	ensures
// verify 		result == (backspace && cursor > 0 && cursor <= 4096 && cursor == end
// verify 			&& chip_at == cursor - 1)
// verify 		!result || (chip_at >= 0 && chip_at < cursor)
{
	if !backspace || cursor < 1 || cursor > 4096 || cursor != end { return false }
	return chip_at == cursor - 1
}

pub fn prompt_ready(staged bool, composing bool, waiting bool, count int, reviewed bool) bool
// verify 	ensures
// verify 		result == (!staged && !composing && !waiting && count >= 0 && count <= 4
// verify 			&& (count == 0 || reviewed))
{
	if staged || composing || waiting || count < 0 || count > 4 { return false }
	return count == 0 || reviewed
}
