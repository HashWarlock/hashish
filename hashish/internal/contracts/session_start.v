module contracts

// Trusted host supplies 0 for server, 1 for a person, 2 for an agent.
// Explicit server choices still have to pass placement on the connector.
pub fn session_start_access(tick int, explicit bool, present bool, use bool, work bool) bool
	ensures
		result == ((tick == 0 && (explicit || present)) || (tick == 1 && present && use)
			|| (tick == 2 && present && work))
		!result || present || (tick == 0 && explicit)
		!result || tick != 2 || work
		!result || tick != 1 || use
{
	if tick == 0 { return explicit || present }
	return present && ((tick == 1 && use) || (tick == 2 && work))
}

// 0 refuse, 1 continue to the next default, 2 accept. A broken
// connection or failed mkdir is always final, even for an implicit choice.
pub fn session_start_result(explicit bool, allowed bool, placed bool, failed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (allowed && placed && !failed)
		(result == 1) == (!explicit && !failed && (!allowed || !placed))
		!failed || result == 0
		!explicit || result != 1
{
	if failed { return 0 }
	if allowed && placed { return 2 }
	return if explicit { 0 } else { 1 }
}

// No fallback after preparation. A grant with the same ticks but a
// different generation cannot publish a previously prepared session.
pub fn session_start_commit(live bool, intact bool, allowed bool, expected int, current int) bool
	ensures
		result == (live && intact && allowed && expected > 0 && expected == current)
		!result || (live && intact && current > 0)
{
	return live && intact && allowed && expected > 0 && expected == current
}
