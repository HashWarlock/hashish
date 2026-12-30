module contracts

// A single oversized message still advances the cursor. Subtraction
// keeps the comparison safe even for the largest input length.
pub fn search_flush(bytes i64, incoming i64) bool
	ensures
		result == (bytes > 0 && incoming >= 0 && (bytes > 262144 || incoming > 262144 - bytes))
		bytes != 0 || !result
		!result || bytes > 0
{
	if bytes <= 0 || incoming < 0 { return false }
	return bytes > 262144 || incoming > 262144 - bytes
}

// After one SQLite receipt: 0 invalid, 1 continue with the same page,
// 2 fetch a fresh page from the server cursor, 3 caught up.
pub fn search_receipt(after i64, sent i64, acknowledged i64, last i64, more bool, current bool) int
	ensures
		result >= 0 && result <= 3
		(result != 0) == (current && after >= 0 && after < sent && sent <= last && last <= 9007199254740991 && acknowledged >= sent && acknowledged <= 9007199254740991)
		result == 0 || acknowledged > after
		result != 1 || (acknowledged == sent && sent < last)
		result != 2 || acknowledged != sent || (sent == last && more)
		result != 3 || (!more && acknowledged == last && acknowledged == sent)
		result == 0 || acknowledged == sent || result == 2
{
	if !current || after < 0 || sent <= after || sent > last || last > 9007199254740991
		|| acknowledged < sent || acknowledged > 9007199254740991 {
		return 0
	}
	if acknowledged != sent { return 2 }
	if sent < last { return 1 }
	return if more { 2 } else { 3 }
}

// Only retain a restored prefix if an earlier transaction recorded the
// exact commitment at its last id. Otherwise rebuild this conversation.
pub fn search_repair_cut(through i64, tail i64, matched bool) i64
	ensures
		result == 0 || (matched && result == tail && result > 0 && result < through && through <= 9007199254740991)
		(result != 0) == (matched && tail > 0 && tail < through && through <= 9007199254740991)
{
	if !matched || tail <= 0 || tail >= through || through > 9007199254740991 { return 0 }
	return tail
}

// The host may retry only if a fresh read confirms the same live
// binding and index generation. Never retry a removal or a stale lease.
pub fn search_retryable(enabled bool, live bool, removed bool, generation bool, opening bool,
	after i64, current i64) bool
	ensures
		result == (enabled && live && !removed && generation && opening && after >= 0 && current >= after && current <= 9007199254740991)
		!result || (live && !removed && current >= after)
{
	return enabled && live && generation && opening && !removed && after >= 0 && current >= after
		&& current <= 9007199254740991
}

// Exactly one delayed attempt per real wake. Pending work stays dormant
// after the timer fires until another commit arrives.
pub fn search_retry_delay(change bool, pending bool, open bool, timer bool) int
	ensures
		result == 0 || result == 1000
		(result == 1000) == (change && pending && open && !timer)
		change || result == 0
{
	return if open && change && pending && !timer { 1000 } else { 0 }
}

pub fn search_timer_fire(open bool, busy bool, current bool, pending bool) bool
	ensures
		result == (open && !busy && current && pending)
		current || !result
{
	return !busy && open && pending && current
}

// A search command never sends a blank or overlong query. Even the
// pending state is gated by the live transcript link provider.
pub fn search_command_phase(units int, installed bool, live bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == !installed
		(result == 1) == (installed && units <= 0)
		(result == 2) == (installed && units > 200)
		(result == 3) == (installed && units >= 1 && units <= 200 && live)
		(result == 4) == (installed && units >= 1 && units <= 200 && !live)
{
	if !installed { return 0 }
	if units <= 0 { return 1 }
	if units > 200 { return 2 }
	return if live { 3 } else { 4 }
}

// Discard late successes and failures equally. Only a fresh response
// with rechecked access may publish an actionable result.
pub fn search_command_reply(pending bool, current bool, live bool, success bool, count int) int
	ensures
		result == 0 || result == 4 || result == 5 || result == 6
		(result == 0) == (!pending || !current)
		(result == 5) == (pending && current && live && success && count == 0)
		(result == 6) == (pending && current && live && success && count > 0 && count <= 36)
		result != 6 || (pending && current && live && success)
{
	if !current || !pending { return 0 }
	if !live || !success || count < 0 || count > 36 { return 4 }
	return if count == 0 { 5 } else { 6 }
}
