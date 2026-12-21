module contracts

// Starts and terminal outcomes partition the event stream. A denied request
// can finish without a start. Reject inconsistent counts instead of guessing.
pub fn telemetry_completed(events i64, started i64) i64
	ensures
		(result == -1) == (started < 0 || started > events)
		result == -1 || (result >= 0 && result <= events && result == events - started)
{
	if started < 0 || started > events {
		return -1
	}
	return events - started
}

pub fn telemetry_outcomes_valid(completed i64, success i64, failure i64, denied i64) bool
	ensures
		result == (success >= 0 && success <= completed && failure >= 0
			&& failure <= completed - success && denied == completed - success - failure)
		!result || (denied >= 0 && denied <= completed)
{
	if success < 0 || success > completed {
		return false
	}
	remaining := completed - success
	return failure >= 0 && failure <= remaining && denied == remaining - failure
}

// Prometheus histograms are cumulative. The final +Inf bucket contains every
// terminal measurement, including durations longer than any finite upper bound.
pub fn telemetry_bucket_valid(previous i64, current i64, completed i64, last bool) bool
	ensures
		result == (previous >= 0 && current >= previous && current <= completed
			&& (!last || current == completed))
{
	if previous < 0 || current < previous || current > completed {
		return false
	}
	return !last || current == completed
}

// Only a verified principal or the explicit anonymous identity may write an
// event. The caller checks each label's bytes against the restricted alphabet.
pub fn telemetry_event_allowed(principal bool, labels bool, trace string, action string, outcome string, elapsed_ms i64) bool
	ensures
		result == (principal && labels && trace != '' && action != '' && elapsed_ms >= 0
			&& (outcome == 'started' || outcome == 'success' || outcome == 'failure'
				|| outcome == 'denied'))
{
	if !principal || !labels || trace == '' || action == '' || elapsed_ms < 0 {
		return false
	}
	return outcome == 'started' || outcome == 'success' || outcome == 'failure' || outcome == 'denied'
}
