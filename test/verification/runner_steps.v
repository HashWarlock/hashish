module contracts

// Failure at t=0, timer, and a new failure after the next fork.
fn runner_second_failure(now i64) int
	ensures
		result == 0 || result == 1000 || result == 2000
		(result == 0) == (now < 1000)
		(result == 1000) == (now >= 3600000)
{
	delay := runner_delay(-1, 0, 0)
	if !runner_timer(true, false, 0, delay, now) { return 0 }
	return runner_delay(0, delay, now)
}

fn runner_expiry_admission(now i64, suspended bool, allowed bool, holds int, closing bool) bool
	ensures
		result == (now >= 1000 && !suspended && allowed && !closing && holds > 0 && holds <= 256)
{
	due := runner_timer(true, closing, 0, runner_delay(-1, 0, 0), now)
	return worker_launch(allowed, suspended, due, holds, closing)
}

fn runner_double_loss(recovered i64, now i64) bool
	requires
		recovered >= 0
		now >= recovered
	ensures
		result == (recovered >= 1000 && now - recovered >= 60000)
{
	due := runner_timer(true, false, 0, 1000, recovered)
	if !due { return false }
	return worker_recover(true, true, recovered, now)
}

fn runner_cancelled_timer(now i64, failed bool, closing bool) bool
	ensures
		result
{
	was_due := runner_timer(failed, closing, 0, 1000, now)
	manual := runner_timer(false, closing, 0, 1000, now)
	closed := runner_timer(failed, true, 0, 1000, now)
	return !manual && !closed && (!was_due || (failed && !closing))
}
