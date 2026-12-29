module contracts

// Recovery is visible only after the running host actually loads the
// corrected version. Editing alone cannot make a failure disappear.
fn control_retry(broken bool, newer bool, loaded bool) int
	ensures
		(result == 8) == (broken && !loaded)
		(result == 9) == (!broken && newer && !loaded)
		(result == 10) == (loaded || (!broken && !newer))
{
	return control_entry(3, true, false, false, false, false, broken && !loaded, newer && !loaded)
}

fn control_two_reasons(repeated bool, invalid bool) int
	ensures
		result == 4 || result == 2
		(result == 2) == invalid
{
	first := control_add(false, false, false)
	second := control_add(true, false, repeated)
	changes := if second == 1 { 2 } else { first }
	return control_priority(0, invalid, false, changes, 1)
}
