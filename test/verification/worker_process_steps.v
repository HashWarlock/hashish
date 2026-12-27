module contracts

// Supplement to the worker traces. These small models compose unchanged
// gate functions. The host supplies accurate state and monotonic times.
// They model decisions only, never OS scheduling or signal delivery.

// A clean stop, a failed start and a lost running link have different
// causes. Only the last can ask the broker for an automatic replacement.
pub fn worker_replacement_step(ready bool, lost bool, prior i64, now i64, held int,
	allowed bool, suspended bool, closing bool) bool
	ensures
		result == (ready && lost && now >= 0 && (prior == -1 ||
			(prior >= 0 && now >= prior && now - prior >= 60000)) &&
			held >= 1 && held <= 256 && allowed && !suspended && !closing)
		!result || (ready && lost && allowed && held > 0)
		!result || (!suspended && !closing)
{
	if !worker_recover(ready, lost, prior, now) { return false }
	return worker_launch(allowed, suspended, true, held, closing)
}

// After publishing a recovery, use its time as the new origin. The next
// generation may lose its link too. Do not enter an immediate restart loop.
pub fn worker_repeated_loss_step(first i64, second i64, admitted bool) bool
	ensures
		result == (admitted && first >= 0 && second >= first && second - first >= 60000)
		!result || second >= 60000
{
	if !worker_recover(true, true, -1, first) { return false }
	if !worker_recover(true, true, first, second) { return false }
	return worker_launch(admitted, false, true, 1, false)
}

// The final release starts a fresh idle interval, independent of the
// previous sleep time. One remaining hold prevents idle shutdown.
pub fn worker_last_release_step(held int, idle bool, released i64, tick i64, seconds int) bool
	ensures
		result == (held == 1 && idle && released >= 0 && tick >= released && seconds > 0 &&
			seconds <= 86400 && tick - released >= seconds * 1000)
		!result || (idle && held == 1)
		!result || tick >= 1000
{
	if !worker_idle_seconds(seconds) { return false }
	remaining := worker_holds(held, -1)
	if remaining != 0 || !idle { return false }
	return worker_idle(true, released, tick, seconds * 1000)
}

// Acquiring and releasing a single extra reference at the same address
// restores the original count. A saturated address refuses the acquisition.
pub fn worker_brief_hold_step(held int) int
	ensures
		(result >= 0) == (held >= 0 && held < 256)
		result == -1 || result == held
		held != 0 || result == 0
{
	next := worker_holds(held, 1)
	if next < 0 { return -1 }
	return worker_holds(next, -1)
}

// After the last release and while no new hold arrives, even a fresh
// authorization and a recoverable loss cannot launch a replacement.
pub fn worker_unheld_loss_step(ready bool, lost bool, prior i64, now i64, allowed bool) bool
	ensures
		!result
{
	held := worker_holds(1, -1)
	if !worker_recover(ready, lost, prior, now) { return false }
	return worker_launch(allowed, false, true, held, false)
}
