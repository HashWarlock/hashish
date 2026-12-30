module contracts

fn page_order_withdrawn(asked bool, inherited bool, workspace bool) bool
	ensures
		result
{
	earlier := page_app_pick(false, false, asked, inherited)
	after := page_app_display(true, true, true, false)
	matched := page_app_handover(workspace, false)
	return earlier >= 0 && after == 1 && !matched && !page_app_piece(false, true, false)
}

fn page_order_default_after_failure(inherited bool, supports bool) bool
	ensures
		result
{
	action := page_default_action(true, false, true, false, supports)
	next := page_app_pick(false, action == 2, true, inherited)
	return action == 2 && next == 0
}

fn page_order_stale_back(person bool, product bool, read bool, present bool) bool
	ensures
		result
{
	current := page_app_display(person, product, read, present)
	tile := page_app_tile(current != 0, true, false)
	fallback := page_default_action(current == 1, false, true, false, true)
	return (person && product && read) || (current == 0 && !tile && fallback == 0)
}

fn page_order_conflicting_ancestor(registered bool, same bool) bool
	ensures
		result
{
	leaf := page_app_ancestor(true, false, false)
	parent := page_app_ancestor(registered, leaf == 1, same)
	return leaf == 1 && (parent == 2) == (registered && !same)
}

fn page_order_no_nested_choice(asked int, preferred int, supports bool) bool
	ensures
		result
{
	entry := page_view_offer(true, true, false, false)
	count := if entry { 1 } else { 0 }
	index := page_view_index(count, asked, preferred, supports)
	return index < 0 && (index == -1) == supports
}

fn page_order_registry_reopened(ticket i64) bool
	ensures
		result
{
	original := page_entry_live(true, true, ticket, ticket)
	replayed := page_entry_live(true, false, ticket, ticket)
	unbound := page_entry_live(false, true, ticket, ticket)
	return (original == (ticket > 0)) && !replayed && !unbound
}
