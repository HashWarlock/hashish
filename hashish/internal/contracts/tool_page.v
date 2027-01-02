module contracts

// A visit is bound to a single signed-in person and product. Different
// tools can resolve different things in that room.
pub fn tool_page_scope(person bool, actor bool, root bool, product bool, room bool, known bool, duplicate bool) bool
	ensures
		result == (person && actor && root && product && room && known && !duplicate)
		!result || (person && actor && product && room)
		!result || (root && known && !duplicate)
{
	return person && actor && root && product && room && known && !duplicate
}

// Never take a submitted row as authority or use a stale toggle to invert
// the current state. The store still checks the bound role at commit.
pub fn tool_page_change(issued i64, current i64, enabled bool, checked bool, requested bool) bool
	ensures
		result == (issued > 0 && issued == current && enabled && checked != requested)
		!result || (current > 0 && issued == current && enabled)
		!result || checked != requested
{
	return issued > 0 && issued == current && enabled && checked != requested
}
