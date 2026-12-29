module contracts

// LocalRunner counts failures less than an hour apart. Store the bounded
// delay instead of an ever growing exponent. No deadline addition can wrap.
// Invalid monotonic samples return zero and never arm a timer.
pub fn runner_delay(last i64, previous int, now i64) int
	ensures
		result == 0 || (result >= 1000 && result <= 600000)
		(result > 0) == (now >= 0 && ((last == -1 && previous == 0) ||
			(last >= 0 && last <= now && previous >= 1000 && previous <= 600000)))
		result == 0 || ((last == -1 || now - last >= 3600000) && result == 1000)
			|| (last >= 0 && now - last < 3600000 &&
				((previous < 300000 && result == previous * 2) ||
				(previous >= 300000 && result == 600000)))
{
	if now < 0 { return 0 }
	if last == -1 && previous == 0 { return 1000 }
	if last < 0 || now < last || previous < 1000 || previous > 600000 { return 0 }
	if now - last >= 3600000 { return 1000 }
	if previous >= 300000 { return 600000 }
	return previous * 2
}

// Expiry only clears a failed slot. The worker launch gate still requires
// a current holder, an unsuspended route and a new authorization.
pub fn runner_timer(failed bool, closing bool, last i64, delay int, now i64) bool
	ensures
		result == (failed && !closing && last >= 0 && now >= last && delay >= 1000 &&
			delay <= 600000 && now - last >= delay)
		!result || (now > last && !closing)
{
	if !failed || closing || last < 0 || now < last || delay < 1000 || delay > 600000 {
		return false
	}
	return now - last >= delay
}

// Accept an explicit timer mode on the pipe only after the idle interval.
// A misspelling must never opt a manual supervisor into automatic restarts.
pub fn runner_option(argc int, option string) int
	ensures
		(result == 1) == ((argc == 1 || argc == 2) && option == '')
		(result == 2) == (argc == 3 && option == 'recover')
		result >= 0 && result <= 2
{
	if argc == 3 && option == 'recover' { return 2 }
	if (argc == 1 || argc == 2) && option == '' { return 1 }
	return 0
}
