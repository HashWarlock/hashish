module contracts

// Each accepted pick receives a fresh local ticket. A full queue never
// cancels a previous operation to make space.
pub fn preference_pick(connected bool, offered bool, changed bool, count int, last i64) i64
	ensures
		result >= 0 && result <= 9007199254740991
		(result > 0) == (connected && offered && changed && count >= 0 && count < 256
			&& last >= 0 && last < 9007199254740991)
		result == 0 || (result > last && result == last + 1)
{
	if !connected || !offered || !changed || count < 0 || count >= 256 || last < 0
		|| last >= 9007199254740991 { return 0 }
	return last + 1
}

// 0 rejects an unknown answer. 1 retires the operation silently.
// Only 2 may clear or replace the refusal visible under the row.
pub fn preference_answer(same bool, waiting bool, ticket i64, last i64) int
	ensures
		result >= 0 && result <= 2
		(result > 0) == (same && waiting && ticket > 0 && ticket <= last && last <= 9007199254740991)
		(result == 2) == (same && waiting && ticket > 0 && ticket == last && last <= 9007199254740991)
		result != 1 || ticket < last
{
	if !same || !waiting || ticket <= 0 || ticket > last || last > 9007199254740991 { return 0 }
	if ticket < last { return 1 }
	return 2
}

// Comparing against the last pick while pending lets a user change
// back to the displayed value before the first request completes.
pub fn preference_change(pending int, displayed bool, picked bool) bool
	ensures
		result == ((pending == 0 && !displayed) || (pending > 0 && !picked))
{
	if pending == 0 { return !displayed }
	return pending > 0 && !picked
}
