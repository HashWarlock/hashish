module contracts

pub fn sandbox_runtime(major int, minor int, patch int) bool
	ensures
		result == (major >= 26 && minor >= 0 && patch >= 0
			&& (major > 26 || minor > 5 || (minor == 5 && patch >= 1)))
		!result || major >= 26
{
	return major >= 26 && minor >= 0 && patch >= 0
		&& (major > 26 || minor > 5 || (minor == 5 && patch >= 1))
}

pub fn sandbox_admit(approved bool, bound bool, trusted bool, source int) bool
	ensures
		result == (approved && bound && trusted && source > 0 && source <= 8388608)
		!result || (approved && trusted && bound)
{
	return approved && bound && trusted && source > 0 && source <= 8388608
}

pub fn sandbox_limit(elapsed i64, bytes int, diagnostics int, frames int) bool
	ensures
		result == (elapsed >= 0 && elapsed < 10000 && bytes >= 0 && bytes <= 1048576
			&& diagnostics >= 0 && diagnostics <= 65536 && frames >= 0 && frames <= 256)
		!result || (bytes + diagnostics >= 0 && bytes + diagnostics <= 1114112)
{
	return elapsed >= 0 && elapsed < 10000 && bytes >= 0 && bytes <= 1048576
		&& diagnostics >= 0 && diagnostics <= 65536 && frames >= 0 && frames <= 256
}

// Only an inert display write or a bounded status can cross this host.
pub fn sandbox_message_action(live bool, ended bool, display bool, exit bool, code i64) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (live && !ended && display && !exit)
		(result == 2) == (live && !ended && !display && exit && code >= 0 && code <= 255)
		result == 0 || (live && !ended)
{
	if !live || ended || display == exit { return 0 }
	if display { return 1 }
	if code < 0 || code > 255 { return 0 }
	return 2
}

pub fn sandbox_publish(admitted bool, same bool, live bool, ended bool, complete bool) bool
	ensures
		result == (admitted && same && live && ended && complete)
		!result || (live && ended && complete)
{
	return admitted && same && live && ended && complete
}
