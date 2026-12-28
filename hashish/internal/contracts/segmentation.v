module contracts

// UTF-16 buffers have explicit lengths. Leave one extra code unit for ICU's
// terminator. Each transform has a strict bound even on hostile inputs.
pub fn segment_capacity(units int) int
	ensures
		(result > 0) == (units > 0 && units <= 524288)
		result == 0 || result == 3 * units + 1
		result >= 0 && result <= 1572865
{
	if units < 1 || units > 524288 { return 0 }
	return 3 * units + 1
}

// ICU warnings are negative. Errors, truncation and empty output from
// nonempty input abort the entire operation.
pub fn segment_written(code int, length int, capacity int) bool
	ensures
		result == (code <= 0 && length > 0 && length < capacity && capacity <= 1572865)
		!result || length <= 1572864
{
	if code > 0 || capacity > 1572865 { return false }
	return length > 0 && length < capacity
}

// ICU general categories 1..5 are letters, 6..8 marks, 9..11 numbers.
pub fn segment_category(category int) bool
	ensures
		result == ((category >= 1 && category <= 5) || (category >= 6 && category <= 8)
			|| (category >= 9 && category <= 11))
{
	return category >= 1 && category <= 11
}

// A word iterator must advance across the entire normalized string, without
// splitting surrogate pairs. -1 rejects, 0 ends, 1 skips, 2 emits one word.
// ICU word status bands are NONE, NUMBER, LETTER, KANA and IDEO.
pub fn segment_step(previous int, end int, length int, status int, split bool) int
	ensures
		result >= -1 && result <= 2
		(result == 0) == (end == -1 && previous == length && length > 0 && length <= 1572864)
		(result > 0) == (previous >= 0 && previous < end && end <= length && length <= 1572864
			&& !split && status >= 0 && status < 500)
		result <= 0 || ((result == 2) == (status >= 100))
		result != 2 || (previous >= 0 && end <= length && previous < end && !split)
{
	if previous < 0 || length <= 0 || length > 1572864 { return -1 }
	if end == -1 && previous == length { return 0 }
	if end <= previous || end > length || split || status < 0 || status >= 500 { return -1 }
	if status < 100 { return 1 }
	return 2
}

// Budget distinct query terms after segmentation. Repeating the same term
// never consumes another slot. -1 rejects, 0 reuses, 1 inserts.
pub fn segment_term(count int, known bool) int
	ensures
		result >= -1 && result <= 1
		(result == 0) == (known && count > 0 && count <= 256)
		(result == 1) == (!known && count >= 0 && count < 256)
		result != 1 || count + 1 <= 256
{
	if count < 0 || count > 256 { return -1 }
	if known && count > 0 { return 0 }
	if known || count == 256 { return -1 }
	return 1
}
