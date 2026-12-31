module contracts

// Pi statusProblem and problemOf (MIT, docs/vroom/PI-LICENSE).
// 1 expired, 2 HTTP response, 3 rejected initialization, 4 RPC error,
// 5 timeout, 6 closed. Any other type uses the bounded code family.
pub fn mcp_failure_reason(kind int, status int, program bool, family int, fetch bool) int
	ensures
		result >= 1 && result <= 10
		(result == 1) == (kind == 1 || (kind == 6 && !program))
		(result == 2) == (kind == 2 && status >= 400)
		(result == 3) == (kind == 3 || (kind == 2 && status < 400))
		(result == 4) == (kind == 4)
		(result == 5) == (kind == 5)
		(result == 6) == (kind == 6 && program)
		(result == 7) == ((kind < 1 || kind > 6) && family == 1)
		(result == 8) == ((kind < 1 || kind > 6) && family == 2)
		(result == 9) == ((kind < 1 || kind > 6) && family != 1 && family != 2 && (family == 3 || fetch))
{
	if kind == 1 { return 1 }
	if kind == 2 { return if status >= 400 { 2 } else { 3 } }
	if kind == 3 { return 3 }
	if kind == 4 { return 4 }
	if kind == 5 { return 5 }
	if kind == 6 { return if program { 6 } else { 1 } }
	if family == 1 { return 7 }
	if family == 2 { return 8 }
	if family == 3 || fetch { return 9 }
	return 10
}

pub fn mcp_show_failure(connected bool, provided bool) bool
	ensures
		result == (!connected && provided)
{
	return !connected && provided
}
