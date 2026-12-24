module main

// The browser can observe an active answer's visibility. The V host
// separately checks the identity, current grants and committed entry.
pub fn watch_answer(revision int, reset int, answer int, read int) bool {
	return reset >= 0 && read >= 0 && answer > reset && answer > read && answer <= revision
}

// Return an updated display code or -1 to ignore an older receipt.
// Polls can preserve a locally confirmed read only for that exact answer.
// 0 idle, 1 unread, 2 working, 3 failed. A read never clears active work.
pub fn merge_answer(answer int, read int, state int, latest int, seen int, status int, poll bool) int {
	if answer < 1 || read < 0 || state < 0 || state > 3 || latest != answer
		|| seen <= read || seen > latest || status < 0 || status > 3 {
		return -1
	}
	if poll && seen != answer { return -1 }
	if state >= 2 { return state }
	if poll { return 0 }
	return status
}

// A completion can be an ordinary reply, a truncated reply or only a
// receipt. The server supplies the overflow decision after checking usage.
// Task summaries can see the reason even without a transcript body.
pub fn completion_notice(length bool, overflow bool, empty_receipt bool) int {
	if !length {
		if overflow { return 1 }
		return 0
	}
	if empty_receipt {
		if overflow { return 5 }
		return 4
	}
	if overflow { return 3 }
	return 2
}

// A retry replaces the original poll deadline, even if a replacement
// worker's clock moved backwards. Zero keeps a malformed wait disabled.
// JS millisecond timestamps must survive the WebAssembly boundary intact.
pub fn generation_deadline(retrying bool, retry_at f64, poll_at f64) f64 {
	at := if retrying { retry_at } else { poll_at }
	if !(at >= 1 && at <= 9007199254740991.0) || f64(i64(at)) != at { return 0 }
	return at
}

pub fn generation_due(now f64, deadline f64) bool {
	return deadline > 0 && now >= deadline
}

// A running poll already consumed its place in the budget. A pending one
// shows the next check, without increasing the generation attempt.
pub fn poll_number(count int, limit int, running bool) int {
	if count < 0 || limit < 1 || limit > 256 || count > limit { return 0 }
	if running { return count }
	if count == limit { return 0 }
	return count + 1
}
