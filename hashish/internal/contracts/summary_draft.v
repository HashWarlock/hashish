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
