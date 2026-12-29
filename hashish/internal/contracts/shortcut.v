module contracts

// 0 pass through, 1 cancel, 2 accept, 3 start, 4 finish.
// Do not take a composition, lone modifier or Tab from the editing control.
pub fn shortcut_record(ignore bool, tab bool, escape bool, enter bool, plain bool, shift bool,
	pending bool, elapsed i64) int
	ensures
		result >= 0 && result <= 4
		(!ignore && !tab) || result == 0
		(result == 1) == (!ignore && !tab && plain && !shift && escape)
		(result == 2) == (!ignore && !tab && plain && !shift && !escape && enter)
		(result == 4) == (!ignore && !tab && (!plain || shift || (!escape && !enter))
			&& pending && elapsed >= 0 && elapsed <= 1000)
		(result == 3) == (!ignore && !tab && !plain && (!pending || elapsed < 0 || elapsed > 1000))
{
	if ignore || tab { return 0 }
	if plain && !shift {
		if escape { return 1 }
		if enter { return 2 }
	}
	if pending && elapsed >= 0 && elapsed <= 1000 { return 4 }
	if plain { return 0 }
	return 3
}

// A preview is never an authorization to invoke. The selected item still has
// to pass the registry's grant and incarnation checks around the host call.
pub fn shortcut_match(size int, first bool, second bool, presses int, elapsed i64, blocked bool) bool
	ensures
		result == (!blocked && first && size == presses && (size == 1
			|| (size == 2 && second && elapsed >= 0 && elapsed <= 1000)))
		!result || (size >= 1 && size <= 2 && !blocked && first)
{
	if blocked || !first || size != presses { return false }
	if size == 1 { return true }
	return size == 2 && second && elapsed >= 0 && elapsed <= 1000
}
