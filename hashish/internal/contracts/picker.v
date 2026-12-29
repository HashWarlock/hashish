module contracts

// In use first, then most recently used, then nearest. Input order
// runs from farthest to nearest. A missing time differs from zero.
pub fn picker_prior(a bool, b bool, used bool, other bool, stamp i64, previous i64, near bool) bool
	ensures
		a == b || result == a
		a != b || !a || result == near
		a != b || a || used == other || result == used
		a != b || a || !used || !other || stamp == previous || result == (stamp > previous)
		a != b || a || used != other || (used && stamp != previous) || result == near
{
	if a != b { return a }
	if a { return near }
	if used != other { return used }
	if used && stamp != previous { return stamp > previous }
	return near
}

// A renamed account or changed model invalidates a cached display entry.
pub fn picker_keep(found bool, same_account bool, same_label bool, same_model bool) bool
	ensures
		result == (found && same_account && same_label && same_model)
		!result || same_account
		!result || same_model
{
	return found && same_account && same_label && same_model
}

// Only the normal query can match an account. The optional flipped
// version, for example 52code, must match one model field.
pub fn picker_term(account bool, name bool, id bool, flipped bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!account && !name && !id && !flipped)
		(result == 1) == (account || name || id)
		(result == 2) == (!account && !name && !id && flipped)
{
	if account || name || id { return 1 }
	if flipped { return 2 }
	return 0
}

pub fn picker_rank(complete bool, prefix bool, provider bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == !complete
		(result == 0) == (complete && (prefix || provider))
		(result == 1) == (complete && !prefix && !provider)
{
	if !complete { return 2 }
	if prefix || provider { return 0 }
	return 1
}

// ICU general categories. Drop combining marks before lowercasing.
// After that, letters and numbers continue a word. Everything else splits it.
pub fn picker_char(group int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == ((group >= 1 && group <= 5) || (group >= 9 && group <= 11))
		(result == 2) == (group >= 6 && group <= 8)
{
	if group >= 6 && group <= 8 { return 2 }
	if group >= 1 && group <= 11 { return 1 }
	return 0
}
