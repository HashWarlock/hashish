module contracts

// Bounds for the reviewed, per-model policy. The initial request is free
// of the retry budget. The largest uncapped delay fits a signed 32-bit int.
pub fn retry_bounds(retries i64, base_ms i64, cap_ms i64) bool
	ensures
		result == (retries >= 0 && retries <= 8 && base_ms >= 1 && base_ms <= 600000
			&& cap_ms >= 1 && cap_ms <= 600000)
{
	return retries >= 0 && retries <= 8 && base_ms > 0 && base_ms <= 600000
		&& cap_ms > 0 && cap_ms <= 600000
}

// A provider limit can only suppress a retry. No response text or headers
// enter this decision, and no worker can add another status to the set.
pub fn retry_http(status int, provider_limit bool) bool
	ensures
		!provider_limit || !result
		result == (!provider_limit && (status == 429 || status == 500 || status == 502
			|| status == 503 || status == 504 || status == 520 || status == 524 || status == 525))
{
	if provider_limit { return false }
	return status == 429 || status == 500 || (status >= 502 && status <= 504)
		|| status == 520 || status == 524 || status == 525
}

// 0 rejects conflicting evidence, 1 is terminal, 2 permits a transient
// retry, 3 records an interruption, 4 requires separate overflow review.
pub fn model_failure(status int, limited bool, interrupted bool, overflow bool) int
	ensures
		result >= 0 && result <= 4
		(result == 1 || result == 2) == (!overflow && !interrupted)
		(result == 2) == (!overflow && !interrupted && !limited && (status == 429 || status == 500
			|| status == 502 || status == 503 || status == 504 || status == 520 || status == 524 || status == 525))
		(result == 3) == (interrupted && !overflow && !limited && status == 0)
		(result == 4) == (overflow && !interrupted && limited && (status == 400 || status == 413
			|| status == 429 || status == 500 || status == 502 || status == 503 || status == 504
			|| status == 520 || status == 524 || status == 525))
{
	if interrupted {
		if overflow || limited || status != 0 { return 0 }
		return 3
	}
	if overflow {
		if limited && (status == 400 || status == 413 || retry_http(status, false)) { return 4 }
		return 0
	}
	if retry_http(status, limited) { return 2 }
	return 1
}

pub fn retry_allowed(enabled bool, transient bool, attempt int, limit int) bool
	ensures
		result == (enabled && transient && attempt >= 1 && attempt <= limit && limit <= 8)
{
	return enabled && transient && attempt > 0 && attempt <= limit && limit <= 8
}

pub fn retry_factor(attempt int) int
	ensures
		result >= 0 && result <= 128
		(result == 0) == (attempt < 1 || attempt > 8)
		(result == 1) == (attempt == 1)
		(result == 2) == (attempt == 2)
		(result == 4) == (attempt == 3)
		(result == 8) == (attempt == 4)
		(result == 16) == (attempt == 5)
		(result == 32) == (attempt == 6)
		(result == 64) == (attempt == 7)
		(result == 128) == (attempt == 8)
{
	if attempt == 1 { return 1 }
	if attempt == 2 { return 2 }
	if attempt == 3 { return 4 }
	if attempt == 4 { return 8 }
	if attempt == 5 { return 16 }
	if attempt == 6 { return 32 }
	if attempt == 7 { return 64 }
	if attempt == 8 { return 128 }
	return 0
}

pub fn retry_delay(factor int, base_ms int, cap_ms int) int
	ensures
		result >= 0 && result <= 600000
		(result == 0) == (base_ms < 1 || base_ms > 600000 || cap_ms < 1 || cap_ms > 600000
			|| factor < 1 || factor > 128)
		result == 0 || (result <= cap_ms && result <= base_ms * factor
			&& (result == cap_ms || result == base_ms * factor))
{
	if base_ms < 1 || base_ms > 600000 || cap_ms < 1 || cap_ms > 600000 { return 0 }
	if factor < 1 || factor > 128 { return 0 }
	delay := base_ms * factor
	if delay > cap_ms { return cap_ms }
	return delay
}

// Milliseconds cross a JavaScript boundary. Refuse an unsafe timestamp
// instead of wrapping a delayed retry into an immediately eligible one.
pub fn retry_deadline(start i64, delay_ms int) i64
	ensures
		(result == 0) == (start < 1 || delay_ms < 1 || delay_ms > 600000
			|| start > 9007199254740991 - delay_ms)
		result == 0 || (result == start + delay_ms && result > start && result <= 9007199254740991)
{
	if start < 1 || delay_ms < 1 || delay_ms > 600000 || start > 9007199254740991 - i64(delay_ms) {
		return 0
	}
	return start + delay_ms
}

// 0 denies a claim, 1 starts an attempt, 2 settles an interrupted lease
// without invoking a provider, and 3 replays an existing terminal outcome.
pub fn scheduled_claim(status string, owner bool, expired bool, now i64, deadline i64) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (owner && status == 'pending' && deadline >= 0 && now >= deadline)
		(result == 2) == (owner && status == 'running' && expired)
		(result == 3) == (owner && (status == 'completed' || status == 'failed' || status == 'aborted'))
{
	if !owner { return 0 }
	if status == 'pending' && deadline >= 0 && now >= deadline { return 1 }
	if status == 'running' && expired { return 2 }
	if status == 'completed' || status == 'failed' || status == 'aborted' { return 3 }
	return 0
}

// Only a transient HTTP status may carry the worker's optional positive
// lower bound. Check the original width before converting it to int.
pub fn retry_hint_valid(status int, hint i64) bool
	ensures
		result == (hint > 0 && hint <= 60000 && (status == 429 || status == 500
			|| status == 502 || status == 503 || status == 504 || status == 520
			|| status == 524 || status == 525))
{
	return hint > 0 && hint <= 60000 && retry_http(status, false)
}
