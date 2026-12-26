module contracts

// A key stays reserved even while its job is blocked. Check arguments
// first, then reuse an existing handle before charging a slot.
pub fn job_start(valid bool, known bool, active int, limit int, held int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (valid && known)
		(result == 2) == (valid && !known && active >= 0 && active <= held && held < 64 && active < limit && limit <= 64)
{
	if !valid { return 0 }
	if known { return 1 }
	if active < 0 || active > held || held >= 64 || active >= limit || limit > 64 { return 0 }
	return 2
}

// Phases 1 pending, 2 running, 3 stopped, 4 finishing, 5 blocked.
// A definition mismatch (6) leaves the saved phase and counter intact.
// Only a lost running reservation consumes a restart. Code 7 records
// an interruption outcome before a worker can be invoked again.
pub fn job_restore(phase int, prior int, compatible bool) (action int, count int)
	requires
		phase >= 1 && phase <= 5
		prior >= 0 && prior <= 5
		phase >= 4 || prior < 5
	ensures
		count >= 0 && count <= 5
		(action == 6) == !compatible
		(action == 7) == (compatible && phase == 2 && prior == 4)
		(action == 1) == (compatible && phase < 4 && (phase != 2 || prior < 4))
		!compatible || phase < 4 || action == phase
		(compatible && phase == 2) || count == prior
		!compatible || phase != 2 || count == prior + 1
{
	if !compatible { return 6, prior }
	if phase >= 4 { return phase, prior }
	if phase != 2 { return 1, prior }
	if prior == 4 { return 7, 5 }
	return 1, prior + 1
}

// 0 idle, 1 reserve, 2 record abort, 3 abandon on resume, 4 finish.
// A recorded outcome always proceeds to finish, even after cancellation.
pub fn job_dispatch(phase int, claimed bool, marked bool, resumed bool, abandon bool, due bool) int
	ensures
		result >= 0 && result <= 4
		(result == 1) == (phase == 1 && !claimed && !marked && !(resumed && abandon))
		(result == 2) == (phase == 1 && !claimed && marked)
		(result == 3) == (phase == 1 && !claimed && !marked && resumed && abandon)
		(result == 4) == (phase == 4 && !claimed && due)
		phase < 5 || result == 0
{
	if claimed { return 0 }
	if phase == 4 && due { return 4 }
	if phase != 1 { return 0 }
	if marked { return 2 }
	if resumed && abandon { return 3 }
	return 1
}

// A stopped or replaced worker cannot change progress or retire a run.
pub fn job_token(closed bool, owner i64, ticket i64, phase int, step int) bool
	ensures
		result == (!closed && ticket > 0 && owner == ticket && phase == step && (step == 2 || step == 4))
{
	return !closed && ticket > 0 && owner == ticket && phase == step && (step == 2 || step == 4)
}

// 0 unknown, 1 mark, 2 retire a blocked run and release its key.
pub fn job_abort(phase int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (phase >= 1 && phase <= 4)
		(result == 2) == (phase == 5 || phase == 6)
{
	if phase == 5 || phase == 6 { return 2 }
	if phase >= 1 && phase <= 4 { return 1 }
	return 0
}

// A cooperative run can still complete successfully after an abort.
// A thrown error after cancellation is reported as an abort.
pub fn job_outcome(returned bool, aborted bool) int
	ensures
		(result == 1) == returned
		(result == 2) == (!returned && aborted)
		(result == 3) == (!returned && !aborted)
		result >= 1 && result <= 3
{
	if returned { return 1 }
	if aborted { return 2 }
	return 3
}

// Failure counts survive restart. Each live attempt has its own backoff.
// Zero means that this failure must block instead of scheduling a retry.
pub fn job_delay(previous int, attempt int) int
	ensures
		(result == 0) == (previous < 0 || previous >= 4 || attempt < 0 || attempt > previous)
		result == 0 || result == 1000 || result == 2000 || result == 4000 || result == 8000
		result == 0 || attempt != 0 || result == 1000
		result == 0 || attempt != 1 || result == 2000
		result == 0 || attempt != 2 || result == 4000
		result == 0 || attempt != 3 || result == 8000
{
	if previous < 0 || previous >= 4 || attempt < 0 || attempt > previous { return 0 }
	if attempt == 0 { return 1000 }
	if attempt == 1 { return 2000 }
	if attempt == 2 { return 4000 }
	return 8000
}

pub fn job_visible(phase int, compatible bool) bool
	ensures
		result == (compatible && phase >= 1 && phase <= 4)
{
	return compatible && phase >= 1 && phase <= 4
}
