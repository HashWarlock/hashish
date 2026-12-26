module contracts

// Exact expiry belongs only to the next recovery transaction. Use this
// same interval for the private summary worker and the room task queue.
pub fn lease_window(until i64, now i64) int
	ensures
		result == -1 || result == 1 || result == 2
		(result == -1) == (until < 1 || until > 9007199254740991 || now < 0 || now > 9007199254740991)
		(result == 1) == (result > 0 && now < until)
		(result == 2) == (result > 0 && now >= until)
{
	if until < 1 || until > 9007199254740991 || now < 0 || now > 9007199254740991 { return -1 }
	if now >= until { return 2 }
	return 1
}

// A malformed checkpoint never counts as an expired worker. -1 rejects
// the record, 0 is idle, 1 may settle and 2 may enter crash recovery.
pub fn lease_state(running bool, attempt int, assigned bool, until i64, now i64) int
	ensures
		result >= -1 && result <= 2
		(result >= 0) == (now >= 0 && now <= 9007199254740991 && assigned == running
			&& ((running && attempt >= 1 && attempt <= 9 && until > 0 && until <= 9007199254740991)
				|| (!running && until == 0)))
		(result == 0) == (result >= 0 && !running)
		(result == 1) == (result >= 0 && running && now < until)
		(result == 2) == (result >= 0 && running && now >= until)
{
	if now < 0 || now > 9007199254740991 || assigned != running { return -1 }
	if !running { return if until == 0 { 0 } else { -1 } }
	if attempt < 1 || attempt > 9 { return -1 }
	return lease_window(until, now)
}

// An interrupted poll has already fired. Only the saved retry clock
// governs its restart, even when the wall clock moved backwards.
pub fn recovery_deadline(retry i64, poll i64) i64
	ensures
		(result == -1) == (retry < 0 || retry > 9007199254740991 || poll < 0 || poll > 9007199254740991)
		result == -1 || (retry > 0 && result == retry) || (retry == 0 && result == poll)
		(result == 0) == (retry == 0 && poll == 0)
{
	if retry < 0 || retry > 9007199254740991 || poll < 0 || poll > 9007199254740991 { return -1 }
	if retry != 0 { return retry }
	return poll
}

pub fn scheduled_attempt(generation bool, running bool, attempt int, enabled bool, limit int) bool
	ensures
		result == (generation && limit >= 0 && limit <= 8 && attempt >= 0 && attempt <= limit + 1
			&& (!running || attempt > 0) && (enabled || attempt <= 1))
		!result || attempt <= 9
{
	if !generation || limit < 0 || limit > 8 || attempt < 0 || attempt > limit + 1 { return false }
	if running && attempt == 0 { return false }
	return enabled || attempt <= 1
}

// Only a reviewed continuation can reuse a consumed attempt. A poll or
// retry would give that same checkpoint a second, conflicting wake path.
pub fn recovery_resume(pending bool, generation bool, attempt int, scheduled bool,
	retrying bool, polling bool, reviewed bool) bool
	ensures
		result == (pending && generation && reviewed && !retrying && !polling
			&& attempt >= 1 && attempt <= 9 && (scheduled || attempt <= 3))
{
	if !pending || !generation || !reviewed || retrying || polling { return false }
	if attempt < 1 || attempt > 9 { return false }
	return scheduled || attempt <= 3
}
