module contracts

// Only a writable, current component may expose an approved action.
// Retained content after a failed replacement is display-only.
pub fn page_form_offer(writable bool, exact bool, enabled bool, epoch i64) bool
	ensures
		result == (writable && exact && enabled && epoch > 0)
{
	return writable && exact && enabled && epoch > 0
}

// One immutable projection binds the callback and the release. Compare
// epochs as well as names to reject removal followed by reinstatement.
pub fn page_form_action(issued i64, live i64, epoch i64, grant i64, same bool, allowed bool) bool
	ensures
		result == (issued >= 0 && live == issued && epoch > 0 && grant == epoch && same && allowed)
{
	return issued >= 0 && issued == live && epoch > 0 && grant == epoch && same && allowed
}

pub fn page_form_inputs(expected int, supplied int, valid bool) bool
	ensures
		result == (expected >= 0 && expected <= 8 && expected == supplied && valid)
{
	return expected >= 0 && expected <= 8 && expected == supplied && valid
}

// Successful transitions consume a revision even if the value repeats.
// -1 never represents a committed record.
pub fn page_form_commit(issued i64, stored i64, before bool, after bool, valid bool) i64
	ensures
		(result > 0) == (before && after && valid && issued == stored && stored >= 0 && stored < 9007199254740991)
		result == -1 || (result > stored && result == stored + 1 && result <= 9007199254740991)
{
	if !before || !after || !valid || issued != stored || stored < 0 || stored >= 9007199254740991 {
		return -1
	}
	return stored + 1
}
