module contracts

// Resolving then reopening via a reply must neither publish a person's
// draft nor resurrect a resolved comment as a draft.
pub fn git_reopen_step(person bool) int
	ensures
		(result == 1) == person
		(result == 2) == !person
{
	initial := git_comment_state(true, person, false, false)
	closed := git_comment_state(false, true, initial == 1, true)
	return git_comment_state(false, false, closed == 1, false)
}

// Even a matching request cannot bypass a revoked grant. A live retry
// cannot prepare another batch after a successful queue admission.
pub fn git_retry_step(live bool, person bool, context bool, model bool, same bool, count int) int
	ensures
		result == 0 || (live && person && context && model && same && count > 0 && count <= 500)
		result == 0 || result == 1
		!live || !person || !context || !model || !same || count <= 0 || count > 500 || result == 1
{
	if git_comment_send(true, false, false, false, count) != 3 { return 0 }
	allowed := git_comment_access(live, person, !person, true, context, model)
	if git_comment_send(allowed, false, true, same, count) != 2 { return 0 }
	return git_comment_send(allowed, true, false, true, count)
}

pub fn git_delete_step(same bool, frozen bool, reply_frozen bool) bool
	ensures
		result == (same && !frozen && !reply_frozen)
{
	if !git_comment_mutate(same, frozen, false, reply_frozen) { return false }
	return git_comment_mutate(same, frozen, true, reply_frozen)
}
