module contracts

// No step may dispatch incompatible data, let cancellation lose to
// abandonment, or rerun a body once a result has been committed.
fn job_next(phase int, prior int, compatible bool, marked bool, abandon bool) int
	requires
		phase >= 1 && phase <= 5
		prior >= 0 && prior <= 5
		phase >= 4 || prior < 5
	ensures
		compatible || result == 0
		phase != 5 || result == 0
		!compatible || phase != 4 || result == 4
		!compatible || phase != 2 || prior != 4 || result == 4
		result != 1 || (!abandon && !marked && phase < 4)
		result != 3 || (abandon && !marked)
{
	action, _ := job_restore(phase, prior, compatible)
	if !job_visible(action, compatible) && action != 7 { return 0 }
	if action == 7 { return job_dispatch(4, false, marked, true, abandon, true) }
	return job_dispatch(action, false, marked, true, abandon, true)
}

fn job_two_interruptions(prior int, progress bool) (action int, count int)
	requires
		prior >= 0 && prior < 4
	ensures
		(action == 7) == (!progress && prior == 3)
		!progress || count == 1
		progress || count == prior + 2
{
	_, first := job_restore(2, prior, true)
	if progress { return job_restore(2, 0, true) }
	return job_restore(2, first, true)
}

fn job_blocked_key(phase int, active int, limit int, held int) (before int, after int)
	requires
		phase == 5 || phase == 6
		held > 0 && held <= 64
		active >= 0 && active < held
		limit > 0 && limit <= 64
	ensures
		before == 1
		(after == 2) == (active < limit)
{
	drop := job_abort(phase) == 2
	return job_start(true, true, active, limit, held), job_start(true, !drop, active, limit, held - 1)
}

fn job_late_worker(first i64, second i64, marked bool, returned bool) (late bool, active bool, result_kind int)
	requires
		first > 0 && second > first
	ensures
		!late && active
		!marked || !returned || result_kind == 1
		!marked || returned || result_kind == 2
{
	return job_token(false, second, first, 2, 2), job_token(false, second, second, 2, 2),
		job_outcome(returned, marked)
}

fn job_retry_limit(prior int) (delay int, dispatch int)
	requires
		prior >= 0 && prior <= 4
	ensures
		(delay == 0) == (prior == 4)
		(dispatch == 4) == (prior < 4)
{
	next := job_delay(prior, prior)
	if next == 0 { return 0, job_dispatch(5, false, false, false, false, true) }
	return next, job_dispatch(4, false, false, false, false, true)
}
