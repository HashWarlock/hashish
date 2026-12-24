module contracts

// Check the target before calling a signal validator. A missing record
// and a closed task never inspect the external value.
pub fn signal_target(found bool, status string, aborted bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == !found
		(result == 1) == (found && (aborted || status == 'terminal' || status == 'completing'))
		(result == 2) == (found && !aborted && status != 'terminal' && status != 'completing')
{
	if !found { return 0 }
	if aborted || status == 'terminal' || status == 'completing' { return 1 }
	return 2
}

// A bad value cannot claim or expire a key. An existing value remains
// a duplicate after consumption, even when a deadline has since passed.
pub fn signal_delivery(valid bool, expired bool, occupied bool, late bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == !valid
		(result == 1) == (valid && expired)
		(result == 2) == (valid && !expired && occupied)
		(result == 3) == (valid && !expired && !occupied && late)
		(result == 4) == (valid && !expired && !occupied && !late)
{
	if !valid { return 0 }
	if expired { return 1 }
	if occupied { return 2 }
	if late { return 3 }
	return 4
}

// Only the first unused value in declaration order may win a sleep.
// A time-only sleep never expires a key.
pub fn signal_wake(ready bool, due bool, listed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!ready && !due)
		(result == 1) == ready
		(result == 2) == (!ready && due && !listed)
		(result == 3) == (!ready && due && listed)
{
	if ready { return 1 }
	if !due { return 0 }
	if listed { return 3 }
	return 2
}
