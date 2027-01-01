module main

// A completion can be an ordinary reply, a truncated reply or only a
// receipt. The server supplies the overflow decision after checking usage.
// Task summaries can see the reason even without a transcript body.
pub fn completion_notice(length bool, overflow bool, empty_receipt bool, short bool) int {
	return int(overflow) + 2 * int(length) * (1 + int(empty_receipt) + 2 * int(short))
}

// Reject NaN, fractions and out-of-range doubles before conversion.
fn valid_ms(at f64, limit f64) bool {
	if !(at >= 1) { return false }
	if !(at <= limit) { return false }
	return f64(i64(at)) == at
}

// A retry replaces the original poll deadline, even if a replacement
// worker's clock moved backwards. Zero keeps a malformed wait disabled.
// JS millisecond timestamps must survive the WebAssembly boundary intact.
pub fn generation_deadline(retrying bool, retry_at f64, poll_at f64) f64 {
	at := if retrying { retry_at } else { poll_at }
	if !valid_ms(at, 9007199254740991.0) { return 0 }
	return at
}

pub fn generation_due(now f64, deadline f64) bool {
	return deadline > 0 && now >= deadline
}

// The same decision gates both submission and task controls. Mode 0 starts
// now, 1 schedules, 2 holds and 3 records a release accepted by the host.
// A release remains effective after the deadline. Zero means no deadline.
// Return 0 invalid, 1 immediate, 2 scheduled, 3 due, 4 held, 5 expired,
// 6 released. The form accepts only 1, 2 and 4 for a new prompt.
pub fn generation_timing(mode int, now f64, at f64) int {
	if !valid_ms(now, 8640000000000000.0) { return 0 }
	if at != 0 && !valid_ms(at, 8640000000000000.0) { return 0 }
	if mode == 0 { return int(at == 0) }
	if mode == 1 && at != 0 { return 2 + int(generation_due(now, at)) }
	if mode == 2 { return 4 + int(generation_due(now, at)) }
	if mode == 3 { return 6 }
	return 0
}

// A running poll already consumed its place in the budget. A pending one
// shows the next check, without increasing the generation attempt.
pub fn poll_number(count int, limit int, running bool) int {
	if count < 0 || limit < 1 || limit > 256 || count > limit { return 0 }
	if running { return count }
	if count == limit { return 0 }
	return count + 1
}
