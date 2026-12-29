module contracts

fn wait_late_step(count int, serial i64, pending bool) int
	ensures
		result == 2 || result == 3
		(result == 3) == pending
{
	return wait_admit(true, pending, count, serial)
}

fn wait_duplicate_step(pending bool, present bool, ended bool) bool
	ensures
		!result
{
	removed := wait_remove(ended, present, pending)
	return wait_remove(ended, present && !removed, pending)
}

fn wait_replay_step(early bool, abort_case bool, pending bool) int
	ensures
		(result == 2) == (abort_case && (!early || !pending))
		(result == 1) == (!abort_case && !early && pending)
		!early || !pending || result == 0
{
	if early && wait_remove(false, true, pending) { return 0 }
	return wait_end(abort_case, pending)
}

fn wait_timeout_step(passed bool, clean bool, readable bool, accepted bool) int
	ensures
		result == 0
{
	status := wait_finish(true, passed, clean)
	cancel := wait_end(status >= 2, false)
	return wait_poll(true, cancel != 0, readable, accepted)
}

fn wait_sibling_step(owns_wait bool, accepted bool) int
	ensures
		(result == 0) == owns_wait
		(result == 2) == (!owns_wait && accepted)
{
	// Only members of the drained case receive its cancellation.
	cancel := if owns_wait { wait_end(true, true) } else { 0 }
	return wait_poll(!owns_wait, cancel != 0, true, accepted)
}

fn wait_page_step(active bool, known bool, count int, serial i64) int
	ensures
		!known || result == 0
		!active || known || result != 0
		active || result == 0
		result != 1 || (serial >= 0 && serial < 2147483647)
{
	admit := wait_admit(!active, false, 0, serial)
	return wait_note(active, known, count, admit == 1)
}

fn wait_crash_step(crash bool, expected bool, settled bool) bool
	ensures
		result == (crash && !expected && !settled)
{
	removed := wait_remove(false, true, settled)
	return wait_crash(crash, expected) && wait_remove(false, !removed, true)
}

fn wait_warning_step(matches bool, allowed bool, passed bool) int
	ensures
		(result == 2) == (matches && !allowed)
		result != 1
{
	clean := wait_warning(matches, allowed) != 2
	return wait_end(wait_finish(false, passed, clean) >= 2, false)
}
