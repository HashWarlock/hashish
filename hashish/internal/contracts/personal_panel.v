module contracts

// A waiting provider may display one prior value for the same person
// and key. A ready provider always wins, including when its value falls
// back to the declaration's default. -1 refuses the whole observation.
pub fn personal_display(person bool, known bool, ready bool, same_person bool, same_key bool) int
	ensures
		result >= -1 && result <= 2
		(result == -1) == (!person || !known)
		(result == 0) == (person && known && !ready && (!same_person || !same_key))
		(result == 1) == (person && known && !ready && same_person && same_key)
		(result == 2) == (person && known && ready)
{
	if !person || !known { return -1 }
	if ready { return 2 }
	if same_person && same_key { return 1 }
	return 0
}

// A cached observation is never sufficient to enable a setter.
pub fn personal_submission(ready bool, same_person bool, same_key bool, valid bool) bool
	ensures
		result == (ready && same_person && same_key && valid)
{
	return ready && same_person && same_key && valid
}
