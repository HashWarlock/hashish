module contracts

fn sandbox_old_runtime_step(major int, minor int, patch int) bool
	ensures
		!result || (major > 26 || (major == 26 && (minor > 5 || (minor == 5 && patch >= 1))))
{
	return sandbox_admit(true, true, sandbox_runtime(major, minor, patch), 1)
}

fn sandbox_forbidden_step(live bool, code i64) bool
	ensures
		!result
{
	return sandbox_message_action(live, false, false, false, code) != 0
}

fn sandbox_changed_step(admitted bool, current bool, same bool) bool
	ensures
		result == (admitted && current && same)
{
	ended := sandbox_message_action(true, false, false, true, 0) == 2
	return sandbox_publish(admitted, same, current, ended, true)
}

fn sandbox_timeout_step(elapsed i64) bool
	ensures
		!result || elapsed < 10000
{
	return sandbox_publish(true, true, true, true, sandbox_limit(elapsed, 0, 0, 1))
}

fn sandbox_late_step(code i64) bool
	ensures
		!result
{
	return sandbox_message_action(true, true, true, false, code) != 0
}
