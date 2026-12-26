module contracts

// The trusted host can lower or raise Pi's default window within this
// limit. Zero means suppress text while still reporting discarded counts.
pub fn tool_window(bytes int, lines int, interval int) bool
	ensures
		result == (bytes >= 0 && bytes <= 1048576 && lines >= 0 && lines <= 1048576 && interval >= 0 && interval <= 3600000)
{
	if bytes < 0 || lines < 0 || interval < 0 { return false }
	return bytes <= 1048576 && lines <= 1048576 && interval <= 3600000
}

// A nonempty skipped prefix has a last byte. If it contains only
// newlines, the producer must report that its last byte was a newline.
pub fn output_skip_valid(tail bool, bytes i64, lines i64, ends bool) bool
	ensures
		result == (tail && bytes >= 0 && lines >= 0 && lines <= bytes
			&& (!ends || lines > 0) && (ends || bytes == 0 || lines < bytes))
		!result || !ends || bytes > 0
{
	if !tail || bytes < 0 || lines < 0 || lines > bytes { return false }
	if ends { return lines > 0 }
	return bytes == 0 || lines < bytes
}

// States 1 accepting, 2 draining, 3 final delivery claimed.
// Events 1 read or append, 2 progress delivery, 3 stop, 4 final delivery.
// Invalid transitions return zero. A closed stream cannot be reopened.
pub fn tool_stream_step(phase int, active bool, event int) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (active && phase == 1 && (event == 1 || event == 2))
		(result == 2) == (active && phase == 1 && event == 3)
		(result == 3) == (active && phase == 2 && event == 4)
		result == 0 || result >= phase
{
	if !active { return 0 }
	if phase == 2 && event == 4 { return 3 }
	if phase != 1 { return 0 }
	if event == 3 { return 2 }
	if event == 1 || event == 2 { return 1 }
	return 0
}

// Charge the new suffix only, at a verified UTF-8 byte boundary.
pub fn tool_charge(bytes int, overlap int) int
	requires
		bytes >= 0 && overlap >= 0 && overlap <= bytes
	ensures
		result >= 0 && result <= bytes
		result + overlap == bytes
		(result == 0) == (overlap == bytes)
{
	return bytes - overlap
}

// Reserve up to three decoded bytes per incoming byte and one pending
// replacement character. Rejection must precede the first partial push.
pub fn tool_counter_room(prior i64, incoming int, skipped i64) bool
	ensures
		result == (prior >= 0 && incoming >= 0 && incoming <= 2147483647 && skipped >= 0
			&& prior <= 9007199254740988 - 3 * i64(incoming)
			&& skipped <= 9007199254740988 - 3 * i64(incoming) - prior)
		!result || (prior <= 9007199254740988 && skipped <= 9007199254740988 - prior)
{
	if prior < 0 || prior > 9007199254740988 || incoming < 0 || incoming > 2147483647 || skipped < 0 {
		return false
	}
	limit := 9007199254740988 - 3 * i64(incoming)
	if prior > limit { return false }
	return skipped <= limit - prior
}
