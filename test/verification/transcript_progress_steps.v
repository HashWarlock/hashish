module contracts

// A hidden answer, a recycled observer and a pre-reset row cannot
// move the user's cursor. This includes an answer in a background tab
// that has already left the viewport by the time the tab returns.
fn transcript_hidden_then_reset(seen int, answer int, reset int, newest int) bool
	ensures
		result
{
	hidden := shown_answer(seen, answer, reset, newest, false, true)
	retired := shown_answer(hidden, answer, reset, newest, true, false)
	old := shown_answer(retired, reset, reset, newest, true, true)
	return hidden == seen && retired == seen && old == seen
}

// An observed answer waits through both a disconnect and the grant
// refresh. It is sent only once until its read receipt or a new report.
fn transcript_resume_read(seen int, reset int, answer int, newest int) bool
	requires
		seen >= 0
		reset >= 0
		answer > seen
		answer > reset
		answer <= newest
	ensures
		result
{
	shown := shown_answer(seen, answer, reset, newest, true, true)
	older := shown_answer(shown, seen, reset, newest, true, true)
	return watch_answer(newest, reset, answer, seen)
		&& shown == answer && older == answer
		&& !dispatch_answer(shown, seen, seen, newest, true, true, false, false, false)
		&& !dispatch_answer(shown, seen, seen, newest, true, false, true, false, false)
		&& !dispatch_answer(shown, seen, seen, newest, false, true, true, false, false)
		&& dispatch_answer(shown, seen, seen, newest, true, true, true, false, false)
		&& !dispatch_answer(shown, seen, seen, newest, true, true, true, true, false)
		&& !dispatch_answer(shown, seen, seen, newest, true, true, true, false, true)
		&& !dispatch_answer(shown, seen, answer, newest, true, true, true, false, false)
}

// Between intersection and commit a newer answer may arrive. The server
// advances only to the shown revision. A later mark from another device
// survives a retry, and a receipt for a different scope is never trusted.
fn transcript_read_then_arrival(seen int, reset int, answer int, newer int) bool
	requires
		seen >= 0
		reset >= 0
		answer > seen
		answer > reset
		newer > answer
	ensures
		result
{
	shown := shown_answer(seen, answer, reset, answer, true, true)
	stored := read_mark_next(seen, shown)
	status := session_status(false, 0, stored, newer)
	return read_mark_allowed(shown, reset, newer, true)
		&& !read_mark_allowed(shown, reset, newer, false)
		&& stored == answer && status == 1
		&& answer_receipt(shown, newer, stored, status, true)
		&& !answer_receipt(shown, newer, stored, status, false)
		&& merge_answer(newer, seen, 1, newer, stored, status, false) == 1
		&& merge_answer(newer, stored, 1, answer, answer, 0, false) == -1
		&& read_mark_next(newer, stored) == newer
}

// A refusal or a malformed success must not suppress the next unread
// message or undo an acknowledged read during a quiet poll.
fn transcript_stale_receipt(sent int, latest int, confirmed int, state int) bool
	requires
		sent > 0
		confirmed < sent
	ensures
		result
{
	return !answer_receipt(sent, latest, confirmed, state, true)
		&& merge_answer(latest, sent, state, latest, confirmed, 0, true) == -1
		&& merge_answer(latest, sent, state, latest, confirmed, 0, false) == -1
}

fn transcript_grant_then_navigation(read bool, listed bool) bool
	ensures
		result
{
	return transcript_resume_route(true, true, true, false, listed) == 1
		&& transcript_resume_route(true, true, true, read, false) == 1
		&& transcript_resume_route(true, true, true, true, true) == 2
		&& transcript_resume_route(false, true, true, read, listed) == 0
		&& transcript_resume_route(true, false, true, read, listed) == 0
		&& transcript_resume_route(true, true, false, read, listed) == 0
}
