module contracts

// Only a continuous run of publications confined to row facts may share
// an access cursor. Unseen writes force holders back to the durable head.
pub fn fact_cursor(known int, head int, access int) int
	ensures
		result == head || result == access
		known == head || result == head
		result != access || known == head || head == access
		head < 0 || (result >= 0 && result <= head)
{
	return if known == head && access >= 0 && access <= head { access } else { head }
}

pub fn fact_quiet(prior int, head int, changes int, only_facts bool) bool
	ensures
		result == (prior >= 0 && prior == head && changes > 0 && only_facts)
		!result || prior == head
{
	return prior >= 0 && prior == head && changes > 0 && only_facts
}

pub fn fact_field(data bool, named bool, seen bool, readable bool) bool
	ensures
		result == (data && named && !seen && readable)
		!data || !seen || !result
{
	return data && named && !seen && readable
}

// Private summaries need a live role, even for an ancestor through
// which a person is allowed to reach a child workspace.
pub fn activity_access(signed bool, live bool, present bool, rank int) bool
	ensures
		result == (signed && live && present && rank >= 1 && rank <= 4)
		!result || signed && present
{
	return signed && live && present && rank >= 1 && rank <= 4
}

pub fn activity_release(same_store bool, same_schema bool, authorized bool, opened i64, now i64, cancelled bool) bool
	ensures
		result == (same_store && same_schema && authorized && opened >= 0 && now >= opened && now <= 9007199254740991 && !cancelled)
		!result || (authorized && !cancelled)
{
	return same_store && same_schema && authorized && opened >= 0 && now >= opened && now <= 9007199254740991 && !cancelled
}

// 0 denied, 1 unresolved (an empty live view), 2 ordered rows.
pub fn fact_selection(permitted bool, installed bool, sortable bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == !permitted
		(result == 2) == (permitted && installed && sortable)
{
	if !permitted { return 0 }
	return if installed && sortable { 2 } else { 1 }
}

// Missing keys come last in either direction. The ID breaks ties.
pub fn fact_order(left bool, right bool, comparison int, descending bool) int
	ensures
		result >= -1 && result <= 1
		!left || right || result == -1
		left || !right || result == 1
		(result == 0) == (left == right && (!left || comparison == 0))
		!left || !right || comparison >= 0 || (result == 1) == descending
		!left || !right || comparison <= 0 || (result == -1) == descending
{
	if left != right { return if left { -1 } else { 1 } }
	if !left || comparison == 0 { return 0 }
	return if (comparison < 0) == descending { 1 } else { -1 }
}

// A source controls a single kind. Only an exact active declaration
// permits repair. Matching summaries are already durable.
pub fn fact_republish(configured bool, current bool, row_matches bool, stored int, active int, same_form bool, same_value bool) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (configured && current && row_matches && stored > 0 && stored == active && same_form)
		result != 2 || !same_value
		result != 1 || same_value
{
	if !configured || !current || !row_matches || stored <= 0 || stored != active || !same_form {
		return 0
	}
	return if same_value { 1 } else { 2 }
}

// Existing seeds can be used again only for an identical request.
// In-flight hooks own no store lock and cannot commit on an old binding.
pub fn seed_action(live bool, valid bool, busy bool, exists bool, same bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (live && valid && !busy && !exists)
		(result == 1) == (live && valid && !busy && exists && same)
{
	if !live || !valid || busy { return 0 }
	if exists { return if same { 1 } else { 0 } }
	return 2
}
