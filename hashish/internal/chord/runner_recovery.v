module chord

// Adapted from Pi Roam's LocalRunner. See docs/vroom/PI-LICENSE.
// This timer belongs to one route, independent of durable task retries.
// Only a settled exit can arm it. Handlers use the owner's monotonic clock.
import hashish.internal.contracts

struct RunnerRecovery {
mut:
	last  i64 = -1
	delay int
}

fn (mut t RunnerRecovery) fail(now i64) {
	t.delay = contracts.runner_delay(t.last, t.delay, now)
	t.last = now
}

// A timer clears only the failed slot, retaining both suspension and
// failure history. Mark the recovery now, even if polling was delayed.
// The caller must recheck holds and admission before every new launch.
pub fn (mut r WorkerRoute) recover_due(now i64, closing bool) !bool {
	if now < r.slot.now_ms { return error('Invalid worker clock') }
	if !contracts.runner_timer(r.slot.status() == .failed, closing, r.recovery.last,
		r.recovery.delay, now) {
		return false
	}
	r.deliver(.retry, now)!
	r.slot.last_recovery_ms = now
	return true
}

// A trusted rollout can repair a failure. It clears failure history for
// failed routes only. As with the timer, it never lifts a user's stop.
pub fn (mut r WorkerRoute) recover_rollout(now i64, closing bool) !bool {
	if now < r.slot.now_ms { return error('Invalid worker clock') }
	if closing || r.slot.status() != .failed { return false }
	r.deliver(.rollout, now)!
	r.recovery = RunnerRecovery{}
	return true
}
