module main

// Only per-menu indices enter the browser module. Zero means "not set"
// and -1 means "present but unavailable", including a blank saved draft.
// An unavailable follow-up is refused. A draft or a saved setting whose
// worker was revoked needs a manual selection even with one worker left.
pub fn provider_choice(count int, saved int, draft int, parent int) int
// verify 	ensures
// verify 		result >= -1 && (result <= count || result == -1)
// verify 		(result == -1) == (count < 0 || saved < -1 || draft < -1 || parent < 0
// verify 			|| saved > count || draft > count || parent > count)
// verify 		result == -1 || parent == 0 || result == parent
// verify 		result == -1 || parent != 0 || draft <= 0 || result == draft
// verify 		result == -1 || parent != 0 || draft != -1 || result == 0
// verify 		result == -1 || parent != 0 || draft != 0 || saved <= 0 || result == saved
// verify 		result == -1 || parent != 0 || draft != 0 || saved != -1 || result == 0
// verify 		result == -1 || parent != 0 || draft != 0 || saved != 0 || ((result == 1) == (count == 1))
// verify 		result == -1 || parent != 0 || draft != 0 || saved != 0 || count == 1 || result == 0
{
	if count < 0 || saved < -1 || draft < -1 || parent < 0
		|| saved > count || draft > count || parent > count { return -1 }
	if parent != 0 { return parent }
	if draft > 0 { return draft }
	if draft < 0 { return 0 }
	if saved > 0 { return saved }
	if saved == 0 && count == 1 { return 1 }
	return 0
}

// 1 lists providers, 2 proposes one, 3 proposes clearing, 4 confirms,
// 5 cancels. A proposal requires an open list. Only an explicit confirm
// may issue a write. A stale scope must be passed as closed (-2).
// Pending -1 is a list with no proposal, 0 clears, 1..count selects.
pub fn provider_command(verb int, number int, count int, pending int) int
// verify 	ensures
// verify 		result >= 0 && result <= 5
// verify 		(result == 1) == (verb == 1 && number == 0)
// verify 		(result == 5) == (verb == 5 && number == 0)
// verify 		(result == 2) == (verb == 2 && number > 0 && number <= count && pending >= -1 && pending <= count)
// verify 		(result == 3) == (verb == 3 && number == 0 && count > 0 && pending >= -1 && pending <= count)
// verify 		(result == 4) == (verb == 4 && number == 0 && count > 0 && pending >= 0 && pending <= count)
{
	if verb == 1 || verb == 5 {
		if number == 0 { return verb }
		return 0
	}
	if count <= 0 || pending < -1 || pending > count { return 0 }
	if verb == 2 && number > 0 && number <= count { return 2 }
	if number != 0 { return 0 }
	if verb == 3 { return 3 }
	if verb == 4 && pending >= 0 { return 4 }
	return 0
}
