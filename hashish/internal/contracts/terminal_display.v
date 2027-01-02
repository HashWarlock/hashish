module contracts

// Pi terminals/screen.ts, pane-screens.ts and selection-hold.ts (MIT,
// docs/vroom/PI-LICENSE). Only a contiguous delta or a full replacement
// can be applied to a display. The first frame is always complete.
pub fn display_accept(live bool, previous i64, next i64, full bool) bool
	ensures
		result == (live && previous >= 0 && next > previous && next <= 9007199254740991
			&& (full || (previous > 0 && next - previous == 1)))
		!result || next > 0
		!result || full || previous > 0
{
	if !live || previous < 0 || next <= previous || next > 9007199254740991 { return false }
	return full || (previous > 0 && next - previous == 1)
}

// 0 no change, 1 change the wrap marker only, 2 replace row contents.
pub fn display_row(present bool, same_width bool, same_cells bool, same_wrap bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (!present || !same_width || !same_cells)
		(result == 1) == (present && same_width && same_cells && !same_wrap)
		(result == 0) == (present && same_width && same_cells && same_wrap)
{
	if !present || !same_width || !same_cells { return 2 }
	if !same_wrap { return 1 }
	return 0
}

pub fn display_size(n int, columns bool) int
	ensures
		result >= 3 && result <= 1000
		!columns || result >= 10
		n <= 1000 || result == 1000
		!columns || n >= 10 || result == 10
		columns || n >= 3 || result == 3
		n < 10 || n > 1000 || result == n
		columns || n < 3 || n > 1000 || result == n
{
	if n > 1000 { return 1000 }
	if columns && n < 10 { return 10 }
	if n < 3 { return 3 }
	return n
}

// Reject overflow, clocks that move back and retired streams. Zero
// explicitly releases the selection. Renewal starts at this event.
pub fn display_deadline(live bool, previous i64, now i64, selecting bool) i64
	ensures
		result >= -1 && result <= 9007199254740991
		(result < 0) == (!live || previous < 0 || now < previous || now > 9007199254725991)
		result < 0 || selecting || result == 0
		result < 0 || !selecting || result == now + 15000
		result < 0 || !selecting || result > now
{
	if !live || previous < 0 || now < previous || now > 9007199254725991 { return -1 }
	if !selecting { return 0 }
	return now + 15000
}

// -1 stale, 0 held, 1 ready. Expiry itself releases the rows.
pub fn display_ready(live bool, previous i64, now i64, deadline i64) int
	ensures
		result >= -1 && result <= 1
		(result < 0) == (!live || previous < 0 || now < previous || now > 9007199254740991 || deadline < 0 || deadline > 9007199254740991)
		result < 0 || ((result == 1) == (now >= deadline))
		result < 0 || ((result == 0) == (now < deadline))
{
	if !live || previous < 0 || now < previous || now > 9007199254740991 || deadline < 0 || deadline > 9007199254740991 {
		return -1
	}
	if now < deadline { return 0 }
	return 1
}

// A wide glyph consumes the next slot. A continuation is never a
// standalone selectable character. -1 rejects malformed emulator input.
pub fn display_span(tail bool, width int, last bool) int
	ensures
		result >= -1 && result <= 2
		(result == 0) == (tail && width == 0)
		(result == 1) == (!tail && width == 1)
		(result == 2) == (!tail && !last && width == 2)
{
	if tail && width == 0 { return 0 }
	if !tail && width == 1 { return 1 }
	if !tail && !last && width == 2 { return 2 }
	return -1
}

// Each row replaces the previous row's byte contribution. Never
// overrun the total or subtract more than the display retained.
pub fn display_budget(used int, removed int, added int) int
	ensures
		result >= -1 && result <= 8388608
		result < 0 || (used >= 0 && used <= 8388608 && removed >= 0 && removed <= used && added >= 0)
		result < 0 || result == used - removed + added
		used < 0 || used > 8388608 || removed < 0 || removed > used || added < 0 || added > 8388608
			|| ((result >= 0) == (used - removed <= 8388608 - added))
{
	if used < 0 || used > 8388608 || removed < 0 || removed > used || added < 0 || added > 8388608 {
		return -1
	}
	if used - removed > 8388608 - added { return -1 }
	return used - removed + added
}

pub fn display_replace(stopped bool, bound bool, listed bool, current bool, same bool) bool
	ensures
		result == (!stopped && bound && listed && current && same)
		!result || listed
		!result || same
{
	return !stopped && bound && listed && current && same
}

// 0 trim final, 1 join directly, 2 trim and terminate with a newline.
pub fn display_join(wrapped bool, last bool) int
	ensures
		(result == 0) == last
		(result == 1) == (wrapped && !last)
		(result == 2) == (!wrapped && !last)
		result >= 0 && result <= 2
{
	if last { return 0 }
	if wrapped { return 1 }
	return 2
}
