module contracts

// Presentation is deliberately weaker than authority. A transcript can
// render before the reader is known. No action is permitted on that basis.
pub fn transcript_reader(person bool, known bool, same bool) bool
	ensures
		result == (person && (!known || same))
{
	return person && (!known || same)
}

// 0 = unavailable, 1 = cancel a custom body, 2 = edit or cancel words.
pub fn transcript_take_back(person bool, known bool, same bool, grant bool, drawn bool) int
	ensures
		result >= 0 && result <= 2
		(result > 0) == (person && known && same && grant)
		(result == 2) == (person && known && same && grant && !drawn)
{
	if !person || !known || !same || !grant { return 0 }
	if drawn { return 1 }
	return 2
}

// 0 = ignore stale or busy, -1 = show failure, 1 = consume, 2 = restore.
pub fn transcript_withdrawal(current bool, busy bool, success bool, words bool) int
	ensures
		(result == 0) == (!current || busy)
		(result == -1) == (current && !busy && !success)
		(result == 1) == (current && !busy && success && !words)
		(result == 2) == (current && !busy && success && words)
{
	if !current || busy { return 0 }
	if !success { return -1 }
	if words { return 2 }
	return 1
}

pub fn transcript_share_note(visible bool, next bool, mode bool, author bool) bool
	ensures
		result == (visible && next && mode && author)
{
	return visible && next && mode && author
}

// The session presence service returns the first four people. A partial
// list is sufficient once the total exceeds its limit. Only an explicit
// toggle can revise a saved choice. 0 = waiting, 1 = direct, 2 = chat.
pub fn transcript_chat_mode(known bool, saved int, here bool, count int, toggle bool) int
	ensures
		result >= 0 && result <= 2
		known || result == 0
		!known || saved != 1 || (result == 2) == toggle
		!known || saved != 2 || (result == 1) == toggle
		!known || (saved != 1 && saved != 2) || result > 0
		!known || saved == 1 || saved == 2 || (result == 0) == (count <= 0 || (!here && count <= 4))
		!known || saved == 1 || saved == 2 || (result == 2) == (count > 1 && (here || count > 4))
{
	if !known { return 0 }
	if saved == 1 {
		if toggle { return 2 }
		return 1
	}
	if saved == 2 {
		if toggle { return 1 }
		return 2
	}
	if count <= 0 || (!here && count <= 4) { return 0 }
	if count > 1 { return 2 }
	return 1
}

// No roster bit, including the size, may be projected through a stale
// share row, another session's thing or a caller who lost Send.
pub fn transcript_chat_probe(person bool, same_session bool, own bool, grant bool, row bool) bool
	ensures
		result == (person && same_session && own && grant && row)
{
	return person && same_session && own && grant && row
}

pub fn transcript_chat_member(admitted bool, valid bool, same bool, sends bool) bool
	ensures
		result == (admitted && valid && !same && sends)
{
	return admitted && valid && !same && sends
}

// One question per group at first, then double the prefix. Shrink to
// the earliest witness or one question on membership changes.
pub fn transcript_chat_prefix(size int, count int, found bool, witness int, waiting bool) int
	requires
		size >= 0 && size <= 4096
		count > 0 && count <= 4096
		witness >= -1 && witness < count
	ensures
		result > 0 && result <= 4096
		size > 0 || result == 1
		size == 0 || result <= size
		!found || witness != -1 || result == 1
		!found || witness < 0 || witness >= size || result == witness + 1
		found || waiting || count >= size || result > count
		found || !waiting || result <= count
{
	if size <= 1 { return 1 }
	mut wanted := count
	if found {
		wanted = if witness < 0 { 1 } else { witness + 1 }
	} else if !waiting {
		wanted = count * 2
	}
	if wanted > size { return size }
	return wanted
}

// Routing is checked again on submit, including for replacement composers.
// 0 = refuse, 1 = direct, 2 = chat. Unknown destinations always fail closed.
pub fn transcript_destination(grant bool, saved_chat bool, resolved bool, others bool, requested int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (grant && (!saved_chat || resolved) && requested == 1)
		(result == 2) == (grant && resolved && others && requested == 2)
{
	if !grant || (saved_chat && !resolved) { return 0 }
	if requested == 1 { return 1 }
	if requested == 2 && resolved && others { return 2 }
	return 0
}

// The native queued-input list and its reusable rows. Neither function
// needs to ship with the browser frame scheduler.
pub fn transcript_queue(steer bool, follow_up bool, reply bool, status bool, ended bool) bool
	ensures
		result == ((steer || follow_up) && !reply && !status && !ended)
{
	return (steer || follow_up) && !reply && !status && !ended
}

pub fn transcript_reuse(held bool, inputs_match bool) bool
	ensures
		result == (held && inputs_match)
{
	return held && inputs_match
}
