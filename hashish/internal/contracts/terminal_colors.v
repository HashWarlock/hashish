module contracts

// Pi terminal-session.ts, terminal-palette.ts and running.ts (MIT,
// docs/vroom/PI-LICENSE). Packed colors are three bytes. The display
// sequence is independent of the emulator's sequence.
pub fn theme_color(value int) bool
	ensures
		result == (value >= 0 && value <= 16777215)
{
	return value >= 0 && value <= 16777215
}

pub fn theme_accept(live bool, same bool, previous i64, next i64) bool
	ensures
		result == (live && same && previous >= 0 && previous < next && next <= 9007199254740991)
		!result || next > 0
		!result || previous < 9007199254740991
{
	return live && same && previous >= 0 && previous < next && next <= 9007199254740991
}

// Prefer the page direction if the corresponding extreme is readable.
// For nearly equal lightness or an unreadable direction, use the larger
// black/white contrast.
pub fn theme_dark(distinct bool, brighter bool, white_ok bool, black_ok bool, prefer_white bool) bool
	ensures
		!distinct || !brighter || !white_ok || result
		!distinct || brighter || !black_ok || !result
		distinct || result == prefer_white
		(distinct && brighter && white_ok) || (distinct && !brighter && black_ok) || result == prefer_white
{
	if distinct {
		if brighter && white_ok { return true }
		if !brighter && black_ok { return false }
	}
	return prefer_white
}

// 0 keep, 1 improve text, 2 also adjust the selection background.
pub fn theme_repair(page_ok bool, selection_ok bool, extreme_ok bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (page_ok && selection_ok)
		result != 2 || !extreme_ok
		extreme_ok || result != 1
{
	if page_ok && selection_ok { return 0 }
	if extreme_ok { return 1 }
	return 2
}

pub fn theme_publish(live bool, use bool, valid bool, page_ok bool, selection_ok bool) bool
	ensures
		result == (live && use && valid && page_ok && selection_ok)
		!result || use
		!result || page_ok && selection_ok
{
	return live && use && valid && page_ok && selection_ok
}

// Mode 2031 is opt-in. Only a live grant and a connected, changed
// session may notify a running program. No replay or offline buffering.
pub fn theme_notice(active bool, granted bool, connected bool, watch bool, changed bool, dark bool) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (active && granted && connected && watch && changed)
		result != 1 || dark
		result != 2 || !dark
{
	if !active || !granted || !connected || !watch || !changed { return 0 }
	if dark { return 1 }
	return 2
}
