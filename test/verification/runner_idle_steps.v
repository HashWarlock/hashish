module contracts

fn runner_idle_boundary(now i64, refs int, calls int, jobs int, linger int, busy i64,
	ending bool) int
	requires
		now >= 0
	ensures
		(result == 3) == (now >= 1000 && !ending && refs == 0 && calls == 0
			&& jobs == 0 && linger == 0 && busy == 0)
		!ending || result == 0
		calls == 0 || result == 0
		linger == 0 || result == 0
{
	quiet := runner_quiet(ending, refs, calls, jobs, linger, busy)
	due := worker_idle(true, 0, now, 1000)
	return runner_idle_action(0, now, 1000, false, quiet, due)
}

fn runner_idle_once(first i64, second i64) int
	requires
		first >= 1000
		second >= first
	ensures
		result == 1
{
	fire := runner_idle_action(0, first, 1000, false, true, worker_idle(true, 0, first, 1000))
	start := if fire == 3 { i64(-1) } else { i64(0) }
	return runner_idle_action(first, second, 1000, false, true, worker_idle(true, start, second, 1000))
}

fn runner_idle_after_linger(now i64, later i64) int
	requires
		now >= 0
		later >= now
	ensures
		now >= 10000 || result == 0
		(result == 3) == (now >= 10000 && later - now >= 1000)
{
	linger := runner_release_activity(true, true, false, 10000)
	done := worker_idle(linger == 1, 0, now, 10000)
	count := if done { 0 } else { 1 }
	quiet := runner_quiet(false, 0, 0, 0, count, 0)
	action := runner_idle_action(0, now, 1000, true, quiet, true)
	if action != 2 { return action }
	return runner_idle_action(now, later, 1000, false, quiet, worker_idle(true, now, later, 1000))
}

fn runner_idle_reacquire(ending bool, count int, last i64) int
	ensures
		!ending || result == 0
		result != 3 || (!ending && (count < 0 || count >= 256 || last < 0 || last >= 9007199254740991))
		ending || count < 0 || count >= 256 || last < 0 || last >= 9007199254740991 || result == 0
{
	next := runner_activity_id(ending, count, last)
	refs := if next > 0 { 1 } else { 0 }
	quiet := runner_quiet(ending, refs, 0, 0, 0, 0)
	return runner_idle_action(0, 1000, 1000, next > 0, quiet, true)
}
