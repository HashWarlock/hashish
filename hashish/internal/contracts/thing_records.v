module contracts

// A pending make may accept records only while no ordinary row exists.
// An archived ordinary row always wins over a stale making flag.
pub fn thing_record_eligible(row bool, archived bool, making bool) bool
	ensures
		result == ((row && !archived) || (!row && making))
		!row || !archived || !result
{
	if row { return !archived }
	return making
}

// Commands 1 reserve, 2 commit, 3 cancel pending, 4 remove committed.
// Actions 0 changed, 1 reserve, 2 collision, 3 promote, 4 delete, 5 no-op.
pub fn thing_record_action(command int, eligible bool, exists bool, same bool, committed bool) int
	ensures
		result >= 0 && result <= 5
		(result == 1) == (command == 1 && eligible && !exists)
		(result == 2) == (command == 1 && eligible && exists)
		(result == 3) == (command == 2 && eligible && exists && same && !committed)
		(result == 4) == (exists && same && ((command == 3 && !committed) || (command == 4 && committed)))
		(result != 3 && result != 4) || (exists && same)
		result != 5 || command == 3 || command == 4
		(command >= 1 && command <= 4) || result == 0
{
	if command == 1 {
		if !eligible { return 0 }
		if exists { return 2 }
		return 1
	}
	if command == 2 {
		if eligible && exists && same && !committed { return 3 }
		return 0
	}
	if command == 3 || command == 4 {
		if exists && same && (committed == (command == 4)) { return 4 }
		return 5
	}
	return 0
}

// Recheck eligibility and the complete staged snapshot before promotion.
// An ABA change of a pending make or a reloaded store also loses the race.
pub fn thing_record_publish(action int, live bool, current bool, same_make bool, approved bool) bool
	ensures
		result == (action == 3 && live && current && same_make && approved)
		current || !result
		same_make || !result
		approved || !result
{
	return action == 3 && live && current && same_make && approved
}

pub fn thing_record_visible(exists bool, exact bool, committed bool, pending bool) bool
	ensures
		result == (exists && exact && committed != pending)
		!result || exists
		exact || !result
{
	return exists && exact && committed != pending
}
