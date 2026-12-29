module contracts

// Never add independent counters. A negative or overflowing contribution
// cannot be cancelled out by a positive one to stop a worker.
pub fn runner_quiet(ending bool, references int, calls int, jobs int, lingering int, busy i64) bool
	ensures
		result == (!ending && references == 0 && calls == 0 && jobs == 0
			&& lingering == 0 && busy == 0)
		!ending || !result
		calls == 0 || !result
		lingering == 0 || !result
		busy == 0 || !result
{
	return !ending && references == 0 && calls == 0 && jobs == 0 && lingering == 0 && busy == 0
}

// A watch notification replaces the timer. A clock tick may consume it
// once. The stop decision always reads the current activity and end latch.
// -1 refuses, 0 disarms, 1 preserves, 2 arms, 3 delivers and disarms.
pub fn runner_idle_action(current i64, now i64, idle int, change bool, quiet bool, due bool) int
	ensures
		result >= -1 && result <= 3
		(result == -1) == (current < 0 || now < current || idle <= 0)
		result < 0 || ((result == 0) == !quiet)
		result < 0 || ((result == 2) == (quiet && change))
		result < 0 || ((result == 3) == (quiet && !change && due))
		result != 3 || (quiet && due && !change && now >= current)
{
	if current < 0 || now < current || idle <= 0 { return -1 }
	if !quiet { return 0 }
	if change { return 2 }
	if due { return 3 }
	return 1
}

// References may linger. Calls, jobs and explicit busy reports end
// immediately. A duplicate release cannot shorten a pending linger.
pub fn runner_release_activity(known bool, reference bool, lingering bool, delay int) int
	ensures
		result >= -1 && result <= 1
		(result == 1) == (known && reference && !lingering && delay > 0)
		(result == 0) == (known && !lingering && delay == 0)
		!lingering || result == -1
		delay >= 0 || result == -1
{
	if !known || lingering || delay < 0 || (delay > 0 && !reference) { return -1 }
	if delay > 0 { return 1 }
	return 0
}

pub fn runner_activity_id(ending bool, count int, previous i64) i64
	ensures
		result >= 0 && result <= 9007199254740991
		(result > 0) == (!ending && count >= 0 && count < 256 && previous >= 0
			&& previous < 9007199254740991)
		result == 0 || (result > previous && result == previous + 1)
		!ending || result == 0
{
	if ending || count < 0 || count >= 256 || previous < 0 || previous >= 9007199254740991 {
		return 0
	}
	return previous + 1
}
