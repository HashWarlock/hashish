module contracts

// A live Git grant binds exactly one author kind. Only people can send
// drafts and that handoff needs a separate context and model decision.
pub fn git_comment_access(live bool, person bool, agent bool, sending bool, context bool, model bool) bool
	ensures
		result == (live && person != agent && (!sending || (person && context && model)))
		live || !result
		!sending || !agent || !result
{
	if !live || person == agent { return false }
	return !sending || (person && context && model)
}

// 1 keeps a draft, 2 opens, 3 resolves.
// A new reply starts its own lifecycle, independent of its parent.
pub fn git_comment_state(creating bool, person bool, draft bool, resolve bool) int
	ensures
		(result == 1) == ((creating && person) || (!creating && draft))
		(result == 2) == ((creating && !person) || (!creating && !draft && !resolve))
		(result == 3) == (!creating && !draft && resolve)
		result > 0 && result <= 3
{
	if creating { return if person { 1 } else { 2 } }
	if draft { return 1 }
	return if resolve { 3 } else { 2 }
}

// Acknowledgement may be lost after the turn was durably queued. Until
// that ambiguity clears, protect the exact rows sent, including replies
// that a deletion of their thread start would cascade to.
pub fn git_comment_mutate(same_author bool, frozen bool, removing bool, child_frozen bool) bool
	ensures
		result == (same_author && !frozen && (!removing || !child_frozen))
		!frozen || !result
		same_author || !result
{
	return same_author && !frozen && !(removing && child_frozen)
}

// 0 rejects, 1 returns the receipt, 2 retries the frozen message,
// 3 prepares a new immutable batch with at most 500 drafts.
pub fn git_comment_send(allowed bool, receipt bool, pending bool, same_request bool, drafts int) int
	ensures
		(result == 1) == (allowed && receipt)
		(result == 2) == (allowed && !receipt && pending && same_request)
		(result == 3) == (allowed && !receipt && !pending && drafts > 0 && drafts <= 500)
		result >= 0 && result <= 3
		allowed || result == 0
{
	if !allowed { return 0 }
	if receipt { return 1 }
	if pending { return if same_request { 2 } else { 0 } }
	return if drafts > 0 && drafts <= 500 { 3 } else { 0 }
}

// Preserve insertion order across same-millisecond writes and clock rollback.
pub fn git_comment_clock(now i64, last i64) i64
	ensures
		(result == 0) == (now <= 0 || last < 0 || last >= 9223372036854775807)
		result == 0 || (result > last && result >= now)
		result == 0 || result == now || result == last + 1
{
	if now <= 0 || last < 0 || last >= 9223372036854775807 { return 0 }
	if now > last { return now }
	return last + 1
}
