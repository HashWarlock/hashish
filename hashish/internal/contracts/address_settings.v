module contracts

// Loading, inherited and nested settings must never offer an edit route.
pub fn address_offer(ready bool, inside bool, editable bool) bool
	ensures
		result == (ready && !inside && editable)
{
	return ready && !inside && editable
}

// Modes 1 add, 2 replace, 3 remove. The result is 0 for no dispatch,
// 1 for an accepted intent, 2 for invalid text, 3 for a duplicate and
// 4 for the list limit. A replacement still fits when all 32 slots are used.
pub fn address_intent(mode int, editable bool, pending bool, present bool, blank bool,
	valid bool, same bool, duplicate bool, count int) int
	ensures
		result >= 0 && result <= 4
		(result == 1) == (editable && !pending && count >= 0 && count <= 32
			&& ((mode == 1 && count < 32 && !blank && valid && !duplicate)
				|| (mode == 2 && count > 0 && present && !blank && valid && !same && !duplicate)
				|| (mode == 3 && count > 0 && present)))
		result == 0 || (editable && !pending && mode >= 1 && mode <= 3 && count >= 0 && count <= 32)
		result == 0 || mode == 1 || (present && count > 0)
		result != 1 || mode == 3 || (valid && !blank && !duplicate)
		result != 1 || mode != 1 || count < 32
		result != 1 || mode != 2 || !same
		result != 2 || !valid
		result != 3 || duplicate
		result != 4 || (count == 32 && mode == 1)
{
	if !editable || pending || mode < 1 || mode > 3 || count < 0 || count > 32 { return 0 }
	if mode != 1 && (!present || count == 0) { return 0 }
	if mode == 3 { return 1 }
	if blank || (mode == 2 && same) { return 0 }
	if !valid { return 2 }
	if duplicate { return 3 }
	return if count == 32 && mode == 1 { 4 } else { 1 }
}

// Commands can be idempotent. An interactive change instead depends on
// the row the editor saw and the availability of its proposed new name.
pub fn address_guarded_change(guarded bool, removing bool, present bool, adding bool, taken bool) bool
	ensures
		result == (!guarded || ((!removing || present) && (!adding || !taken)))
		!result || !guarded || !removing || present
		!result || !guarded || !adding || !taken
{
	return !guarded || ((!removing || present) && (!adding || !taken))
}

pub fn address_finish(issued int, reply int, current bool, accepted bool) bool
	ensures
		result == (current && accepted && issued > 0 && issued == reply)
{
	return issued > 0 && issued == reply && current && accepted
}

pub fn address_clear_draft(added bool, committed bool, unchanged bool) bool
	ensures
		result == (added && committed && unchanged)
{
	return added && committed && unchanged
}
