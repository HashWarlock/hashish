module contracts

// Zero keeps the host registration. Only foreground work requires
// a native replacement. Background cleanup may be declined.
pub fn timer_fallback(background bool, accepted bool, failed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (accepted && !failed)
		(result == 1) == (!background && (failed || !accepted))
		(result == 2) == (background && (failed || !accepted))
{
	if accepted && !failed { return 0 }
	if background { return 2 }
	return 1
}

pub fn timer_report(background bool, accepted bool, failed bool, reported bool) bool
	ensures
		result == ((background && failed) || (!background && (failed || !accepted) && !reported))
{
	if background { return failed }
	return !reported && (failed || !accepted)
}

// The callback and disarm paths share one transition to a final state.
// An abandoned host callback cannot beat the fallback timer.
pub fn timer_claim(settled bool, native bool, origin bool, cancel bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (settled || (!cancel && native != origin))
		(result == 1) == (!settled && !cancel && native == origin)
		(result == 2) == (!settled && cancel)
{
	if settled { return 0 }
	if cancel { return 2 }
	if native != origin { return 0 }
	return 1
}

pub fn timer_slice(ms i64) i64
	ensures
		result >= 0 && result <= 2147483647
		(ms <= 0 && result == 0) || (ms > 0 && ms <= 2147483647 && result == ms)
			|| (ms > 2147483647 && result == 2147483647)
		ms <= 0 || (result > 0 && ms - result >= 0 && ms - result < ms)
{
	if ms <= 0 { return 0 }
	if ms > 2147483647 { return 2147483647 }
	return ms
}
