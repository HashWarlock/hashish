module contracts

// Pi terminals/machine-terminals.ts, host.ts and env/docs/protocol.md
// (MIT, docs/vroom/PI-LICENSE). A held Settings view belongs to one
// person, one machine and a single authorization epoch.
pub fn kept_grant(person bool, live bool, use bool, edit bool, closing bool, now i64, expires i64,
	epoch i64) bool
	ensures
		result == (person && live && use && (!closing || edit) && now >= 0 && expires > now && epoch > 0)
		!result || person
		!result || !closing || edit
{
	return person && live && use && (!closing || edit) && now >= 0 && expires > now && epoch > 0
}

pub fn kept_current(valid bool, active bool, before i64, after i64, prior i64, now i64, deadline i64) bool
	ensures
		result == (valid && active && before > 0 && before == after && prior >= 0 && now >= prior && now < deadline)
		!result || now < deadline
		!result || now >= 0
{
	return valid && active && before > 0 && before == after && prior >= 0 && now >= prior && now < deadline
}

// Schedule from completion, including after a failed read. Never wrap.
pub fn kept_next(now i64) i64
	ensures
		result == -1 || (result >= 5000 && result <= 9007199254740991)
		(result == -1) == (now < 0 || now > 9007199254735991)
		result == -1 || result == now + 5000
{
	if now < 0 || now > 9007199254735991 { return -1 }
	return now + 5000
}

// -1 unavailable, 0 use current state, 1 fetch a new list.
pub fn kept_poll(live bool, busy bool, readers int, now i64, due i64, force bool) int
	ensures
		result >= -1 && result <= 1
		(result < 0) == (!live || busy || readers <= 0 || now < 0 || due < 0)
		result < 0 || (result == 1) == (force || now >= due)
		result != 1 || live && readers > 0
{
	if !live || busy || readers <= 0 || now < 0 || due < 0 { return -1 }
	if force || now >= due { return 1 }
	return 0
}

// A failed read can never be mistaken for an empty replacement.
// -1 failed, 0 unchanged, 1 full list, 2 ordered changes.
pub fn kept_update(failed bool, initial bool, recovered bool, changed bool) int
	ensures
		result >= -1 && result <= 2
		(result == -1) == failed
		(result == 1) == (!failed && (initial || recovered))
		(result == 2) == (!failed && !initial && !recovered && changed)
		(result == 0) == (!failed && !initial && !recovered && !changed)
{
	if failed { return -1 }
	if initial || recovered { return 1 }
	if changed { return 2 }
	return 0
}

// Wire lengths exclude the four-byte prefix. Check the fixed part
// before subtracting it. A response must match the outstanding call.
pub fn kept_frame(length i64, json_length i64, received i64, expected i64, actual i64) bool
	ensures
		result == (length >= 11 && length <= 16777216 && json_length >= 2
			&& json_length <= length - 9 && received == length + 4
			&& expected > 0 && expected < 4294967296 && expected == actual)
		!result || received >= 15
		!result || received >= json_length + 13
{
	if length < 11 || length > 16777216 || json_length < 2 || json_length > length - 9 {
		return false
	}
	return received == length + 4 && expected > 0 && expected < 4294967296 && expected == actual
}

// Only a matching host record can override a tag. A conflicting
// binding or an in-progress open cannot be closed as an orphan.
pub fn kept_match(registered bool, same bool, pending bool, conflict bool) int
	ensures
		result >= -1 && result <= 1
		(result == 1) == (registered && same && !pending && !conflict)
		(result == 0) == (!registered && !conflict && !pending)
		result != 1 || same
{
	if conflict || pending { return -1 }
	if !registered { return 0 }
	if !same { return -1 }
	return 1
}

// A unique, metadata-matched holder proves creation. It does not
// prove execution of an input sequence that followed creation.
pub fn kept_adopt(pending bool, opening bool, bare bool, matched int, same bool, live bool) bool
	ensures
		result == (pending && opening && bare && matched == 1 && same && live)
		!result || matched == 1
		!result || bare
{
	return pending && opening && bare && matched == 1 && same && live
}

// 1 gone (closed or ENOENT), 0 explicit refusal, -1 indeterminate.
// A lost response must leave the existing durable fence intact.
pub fn kept_outcome(answer bool, closed bool, absent bool, rejected bool) int
	ensures
		result >= -1 && result <= 1
		(result == 1) == (answer && !rejected && (closed != absent))
		(result == 0) == (answer && rejected && !closed && !absent)
		result != 1 || answer
{
	if !answer { return -1 }
	if rejected && !closed && !absent { return 0 }
	if !rejected && closed != absent { return 1 }
	return -1
}

pub fn kept_start(requested i64, start i64, skipped i64, end i64) bool
	ensures
		result == (requested >= 0 && requested <= 9007199254740991 && start >= 0 && start <= end
			&& end <= 9007199254740991 && skipped >= 0
			&& ((requested <= end && start >= requested && skipped == start - requested)
				|| (requested > end && start == end && skipped == 0)))
		!result || start <= end
		!result || skipped <= start
{
	if requested < 0 || requested > 9007199254740991 || start < 0 || start > end
		|| end > 9007199254740991 || skipped < 0 {
		return false
	}
	if requested > end { return start == end && skipped == 0 }
	return start >= requested && skipped == start - requested
}

// Backoff for a lost connection only. The host resets it after attach.
pub fn kept_retry(delay int) int
	ensures
		result >= 1000 && result <= 30000
		delay > 0 || result == 1000
		delay < 15000 || result == 30000
		delay < 500 || delay >= 15000 || result == 2 * delay
{
	if delay < 500 { return 1000 }
	if delay >= 15000 { return 30000 }
	return delay * 2
}

// host.ts reattach and follow treat the same failure differently.
// A reset before the first attachment only calls for a retry.
pub fn kept_missing(attached bool, absent bool, reset bool) bool
	ensures
		result == ((!attached && absent && !reset) || (attached && reset && !absent))
		!result || absent != reset
		attached || !reset || !result
{
	if absent == reset { return false }
	if attached { return reset }
	return absent
}
