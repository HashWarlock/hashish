module contracts

// Operators in order are <, <=, > and >=. The relation compares the
// viewport to its bound and must describe less, equal or greater.
pub fn media_compare(op int, relation int) bool
	ensures
		result == ((op == 1 && relation == -1) || (op == 2 && (relation == -1 || relation == 0))
			|| (op == 3 && relation == 1) || (op == 4 && (relation == 1 || relation == 0)))
		!result || (op >= 1 && op <= 4 && relation >= -1 && relation <= 1)
		relation != 0 || result == (op == 2 || op == 4)
{
	if relation < -1 || relation > 1 { return false }
	if op == 1 { return relation < 0 }
	if op == 2 { return relation <= 0 }
	if op == 3 { return relation > 0 }
	return op == 4 && relation >= 0
}

// -1 refuses, 0 retains the existing registration, 1 subscribes.
pub fn media_subscribe(valid bool, exists bool, listeners int, lists int) int
	ensures
		result >= -1 && result <= 1
		result != 0 || (exists && valid && listeners > 0 && lists > 0)
		result != 1 || (valid && !exists && listeners >= 0 && listeners + 1 <= 256)
		result != 1 || listeners > 0 || (lists >= 0 && lists + 1 <= 256)
		result != 1 || (lists >= 0 && lists <= 256)
		!valid || listeners != 0 || exists || lists < 0 || lists >= 256 || result == 1
{
	if !valid || listeners < 0 || listeners > 256 || lists < 0 || lists > 256 { return -1 }
	if listeners > 0 && lists == 0 { return -1 }
	if exists {
		if listeners == 0 { return -1 }
		return 0
	}
	if listeners >= 256 || (listeners == 0 && lists >= 256) { return -1 }
	return 1
}

pub fn media_changed(listening bool, told bool, matches bool) bool
	ensures
		result == (listening && told != matches)
		!result || listening
{
	return listening && told != matches
}
