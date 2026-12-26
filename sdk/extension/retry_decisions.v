module extension

// Standalone workers cannot import the harness. Prove the local gates on
// the same bodies they use before emitting a redacted interruption.
fn retry_status(status int) bool
	ensures
		result == (status == 429 || status == 500 || status == 502 || status == 503
			|| status == 504 || status == 520 || status == 524 || status == 525)
{
	return status == 429 || status == 500 || (status >= 502 && status <= 504)
		|| status == 520 || status == 524 || status == 525
}

// model_limit_candidate identifies the statuses on which a limit signal
// can matter. Only the host decides whether an attempt can be scheduled.
pub fn model_limit_candidate(status int) bool
	ensures
		result == (status == 400 || status == 413 || status == 429 || status == 500
			|| status == 502 || status == 503 || status == 504 || status == 520
			|| status == 524 || status == 525)
{
	return status == 400 || status == 413 || retry_status(status)
}

// The wire carries one status with at most one veto, or one interruption.
// Context overflow is distinct from a provider limit at this boundary.
fn worker_failure_valid(status int, interrupted bool, limited bool, overflow bool) bool
	ensures
		result == ((interrupted && status == 0 && !limited && !overflow)
			|| (!interrupted && status >= 400 && status <= 599 && !limited && !overflow)
			|| (!interrupted && limited && !overflow && (status == 429 || status == 500
				|| status == 502 || status == 503 || status == 504 || status == 520 || status == 524 || status == 525))
			|| (!interrupted && !limited && overflow && (status == 400 || status == 413 || status == 429
				|| status == 500 || status == 502 || status == 503 || status == 504 || status == 520
				|| status == 524 || status == 525)))
		!result || (!limited || !overflow)
		!result || !interrupted || (status == 0 && !limited && !overflow)
{
	if interrupted { return status == 0 && !limited && !overflow }
	if limited { return !overflow && retry_status(status) }
	if overflow { return model_limit_candidate(status) }
	return status >= 400 && status <= 599
}

fn stream_retry_allowed(size int, valid bool, limited bool, overflow bool, transient bool) bool
	ensures
		result == (size > 0 && size <= 65536 && valid && !limited && !overflow && transient)
		!result || (!limited && !overflow)
{
	if !valid || size < 1 || size > 65536 || limited || overflow { return false }
	return transient
}

// The caller supplies the adjacent byte or -1 at an edge. Numeric HTTP
// statuses allow an underscore next to the code. Socket errors do not.
fn stream_code_edge(adjacent int, socket bool) bool
	ensures
		result == (adjacent >= -1 && adjacent <= 255 && !(adjacent >= 48 && adjacent <= 57)
			&& !(adjacent >= 65 && adjacent <= 90) && !(adjacent >= 97 && adjacent <= 122)
			&& (!socket || adjacent != 95))
{
	if adjacent < -1 || adjacent > 255 || (adjacent >= 48 && adjacent <= 57)
		|| (adjacent >= 65 && adjacent <= 90) || (adjacent >= 97 && adjacent <= 122) { return false }
	return !socket || adjacent != 95
}

// Pi uses one optional ECMAScript dot without the unicode flag. It cannot
// span an astral character or one of the four line terminators.
fn stream_separator(code int) bool
	ensures
		result == (code >= 0 && code <= 65535 && code != 10 && code != 13 && code != 8232
			&& code != 8233 && (code < 55296 || code > 57343))
{
	if code < 0 || code > 65535 || (code >= 55296 && code <= 57343) { return false }
	return code != 10 && code != 13 && code != 8232 && code != 8233
}

// A header longer than the default Pi provider cap is a veto. Do not
// truncate it to an earlier wake. Zero means no positive lower bound.
fn bounded_header_delay(deadline i64, now i64) int
	ensures
		result >= 0 && result <= 60001
		(result == 0) == (now < 0 || now > 9007199254740991 || deadline <= now)
		(result == 60001) == (now >= 0 && now <= 9007199254740991 && deadline > now + 60000)
		result == 0 || result == 60001 || result == deadline - now
{
	if now < 0 || now > 9007199254740991 || deadline <= now { return 0 }
	if deadline > now + 60000 { return 60001 }
	return int(deadline - now)
}

fn worker_hint_valid(status int, interrupted bool, limited bool, overflow bool, hint int) bool
	ensures
		result == (hint == 0 || (hint > 0 && hint <= 60000 && !interrupted && !limited
			&& !overflow && (status == 429 || status == 500 || status == 502 || status == 503
				|| status == 504 || status == 520 || status == 524 || status == 525)))
{
	if hint == 0 { return true }
	return hint > 0 && hint <= 60000 && !interrupted && !limited && !overflow && retry_status(status)
}

// Check counts before any conversion to machine-sized integers.
fn worker_usage_valid(input i64, output i64) bool
	ensures
		result == (input >= 0 && input <= 10000000 && output >= 0 && output <= 10000000)
{
	return input >= 0 && input <= 10000000 && output >= 0 && output <= 10000000
}

fn worker_first_text(ms i64) bool
	ensures
		result == (ms >= 0 && ms <= 55000)
{
	return ms >= 0 && ms <= 55000
}
