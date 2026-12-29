module contracts

pub fn personal_offline_step(signed bool, known bool, person bool, key bool) bool
	ensures
		result
{
	source := personal_display(signed, known, false, person, key)
	return source != 2 && (source != 1 || (signed && known && person && key))
		&& !personal_submission(source == 2, person, key, true)
}

pub fn personal_reconnect_step(person bool, key bool, version i64, valid bool) bool
	ensures
		result
{
	live := personal_display(true, true, true, false, false)
	proposal := personal_submission(live == 2, person, key, valid)
	stored := personal_next(proposal, 1, version, 0, 0)
	return live == 2 && (stored == 0 || (person && key && valid && version <= 1))
}

pub fn personal_signout_step(ready bool, key bool, valid bool) bool
	ensures
		result
{
	source := personal_display(false, true, ready, true, key)
	return source < 0 && !personal_submission(source == 2, true, key, valid)
}
