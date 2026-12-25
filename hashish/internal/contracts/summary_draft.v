module contracts

pub fn summary_draft_access(read bool, write bool, context bool, run bool, generate bool) bool
	ensures
		result == (read && write && context && run && generate)
{
	if !read || !write || !context { return false }
	return run && generate
}

// 0 refuses a changed request, live lease, terminal failure or exhausted
// attempt budget. 1 leases work. 2 returns an existing private result.
pub fn summary_draft_route(state string, matches bool, attempts int, busy bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (matches && !busy && ((state == 'new' && attempts == 0)
			|| (state == 'running' && attempts >= 1 && attempts < 3)))
		(result == 2) == (matches && state == 'complete' && attempts >= 1 && attempts <= 3)
{
	if !matches || attempts < 0 || attempts > 3 { return 0 }
	if state == 'complete' && attempts > 0 { return 2 }
	if busy || attempts >= 3 { return 0 }
	if state == 'new' && attempts == 0 { return 1 }
	if state == 'running' && attempts > 0 { return 1 }
	return 0
}

pub fn summary_draft_settle(owns bool, live bool, reviewed bool, approved bool) bool
	ensures
		result == (owns && live && reviewed && approved)
{
	if !owns || !live { return false }
	return reviewed && approved
}

// Cancellation can consume a sleeping or in-flight request once. A
// duplicate may return its own receipt, never a text or a worker lease.
pub fn summary_cancel(state string, matches bool, opted bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (matches && opted && (state == 'retry' || state == 'running'))
		(result == 2) == (matches && opted && state == 'cancelled')
{
	if !matches || !opted { return 0 }
	if state == 'cancelled' { return 2 }
	if state == 'retry' || state == 'running' { return 1 }
	return 0
}

// Approved retries count every dispatch including an expired worker. A
// wake may return the waiting receipt (3) or recover an expired lease (4).
pub fn summary_retry_route(state string, attempt int, limit int, busy bool, due bool) int
	ensures
		result >= 0 && result <= 4
		(result == 1) == (limit >= 1 && limit <= 8 && !busy
			&& ((state == 'new' && attempt == 0)
				|| (state == 'retry' && attempt >= 1 && attempt <= limit && due)))
		(result == 2) == (limit >= 1 && limit <= 8 && state == 'complete'
			&& attempt >= 1 && attempt <= limit + 1)
		(result == 3) == (limit >= 1 && limit <= 8 && state == 'retry'
			&& attempt >= 1 && attempt <= limit && !due)
		(result == 4) == (limit >= 1 && limit <= 8 && state == 'running'
			&& attempt >= 1 && attempt <= limit && !busy)
{
	if limit < 1 || limit > 8 { return 0 }
	if state == 'new' && attempt == 0 && !busy { return 1 }
	if attempt < 1 || attempt > limit + 1 { return 0 }
	if state == 'complete' { return 2 }
	if attempt > limit { return 0 }
	if state == 'retry' && !due { return 3 }
	if busy { return 0 }
	if state == 'retry' { return 1 }
	if state == 'running' { return 4 }
	return 0
}
