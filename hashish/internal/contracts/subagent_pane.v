module contracts

// A completed spawn records a conversation even if its name has since
// been reused. Only an unbound script may look up an active name.
pub fn sub_reference(bound bool, same_key bool, same_name bool, archived bool) bool
	ensures
		result == (same_name && ((bound && same_key) || (!bound && !archived)))
		!result || !archived || (bound && same_key)
		!result || !bound || same_key
{
	if !same_name { return false }
	if bound { return same_key }
	return !archived
}

// After an unlocked transcript read the visit must still identify the
// same target. A newly archived or restored tab must be rendered again.
pub fn sub_pane_reply(same_id bool, same_name bool, same_state bool, valid bool) bool
	ensures
		result == (same_id && same_name && same_state && valid)
		!result || (same_id && same_state)
{
	if !same_id || !same_name { return false }
	return same_state && valid
}
