module contracts

// Two passes. Reserve the name even if its trigger is later refused.
// 0 accept, 1 report a duplicate name, 2 report a different matcher.
pub fn transcript_conflict(duplicate bool, taken bool, same_position bool, same_spaces bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == duplicate
		(result == 2) == (!duplicate && taken && (!same_position || !same_spaces))
		(result == 0) == (!duplicate && (!taken || (same_position && same_spaces)))
{
	if duplicate { return 1 }
	if taken && (!same_position || !same_spaces) { return 2 }
	return 0
}

// An open-only side panel has no entry in the add menu.
pub fn transcript_menu(session bool, side bool, menu bool) bool
	ensures
		result == (session && side && menu)
{
	return session && side && menu
}

// A host with no shape has an empty piece. A rejected value must be
// replaced by a valid start. Without that start there is no safe route.
// -1 refuse, 0 keep, 1 replace.
pub fn transcript_side_route(shaped bool, empty bool, parsed bool, start bool) int
	ensures
		result >= -1 && result <= 1
		(result == -1) == (shaped && !parsed && !start)
		(result == 0) == ((!shaped && empty) || (shaped && parsed))
		(result == 1) == ((!shaped && !empty) || (shaped && !parsed && start))
{
	if !shaped {
		if empty { return 0 }
		return 1
	}
	if parsed { return 0 }
	if start { return 1 }
	return -1
}

// A refused or expired native panel must never publish an answer.
pub fn transcript_control(session bool, composer bool, available bool, winner bool) bool
	ensures
		result == ((session != composer) && available && winner)
		!result || (available && winner)
{
	return (session != composer) && available && winner
}
