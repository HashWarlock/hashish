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
