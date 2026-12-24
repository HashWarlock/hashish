module contracts

// A scheduled request waits for time alone. A held request may have a
// deadline but can start only after its owner released it. A previously
// recorded signal wins even when the next runner starts after the cutoff.
// 0 leaves the task asleep, 1 starts it and 2 retires it without a lease.
pub fn generation_wake(owner bool, held bool, released bool, due bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (owner && ((held && released) || (!held && !released && due)))
		(result == 2) == (owner && held && !released && due)
		!owner || !released || held || result == 0
{
	if !owner { return 0 }
	if released { return if held { 1 } else { 0 } }
	if !due { return 0 }
	if held { return 2 }
	return 1
}

// Keep start and expiry instants in the portable range of browser dates.
pub fn generation_instant(ms i64, invalid int) bool
	ensures
		result == (invalid == 0 && ms >= 1 && ms <= 8640000000000000)
{
	return invalid == 0 && ms >= 1 && ms <= 8640000000000000
}
