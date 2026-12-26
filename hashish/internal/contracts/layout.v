module contracts

// Check the decoded number and its conversion status before narrowing it.
pub fn layout_coordinate(value i64, outside int) bool
	ensures
		result == (outside == 0 && value >= -100000 && value <= 100000)
{
	return outside == 0 && value >= -100000 && value <= 100000
}

// Each edit names either one authorized product or two distinct authorized
// endpoints. The field count excludes any extra caller-supplied metadata.
pub fn layout_edit(action string, fields int, member bool, endpoints bool, same bool) bool
	ensures
		result == ((action == 'move' && fields == 5 && member)
			|| ((action == 'connect' || action == 'disconnect') && fields == 4 && endpoints && !same))
{
	if action == 'move' {
		return fields == 5 && member
	}
	return fields == 4 && endpoints && !same && (action == 'connect' || action == 'disconnect')
}

// Zero means a card or pair with no stored edit. Deleting a connection
// preserves its positive revision so a stale reconnect cannot recreate it.
pub fn layout_version(value i64, outside int) bool
	ensures
		result == (outside == 0 && value >= 0 && value <= 2147483647)
{
	return outside == 0 && value >= 0 && value <= 2147483647
}

// A writer holds the database lock from reading current until commit.
// -1 signals a conflict, 0 refuses invalid or exhausted revisions.
pub fn layout_next(current int, submitted int) int
	ensures
		result >= -1 && result <= 2147483647
		(result == -1) == (current >= 0 && current <= 2147483647 && submitted >= 0 && submitted <= 2147483647 && submitted != current)
		(result > 0) == (submitted == current && current >= 0 && current < 2147483647)
		result <= 0 || (result == current + 1 && result > submitted)
{
	if current < 0 || current > 2147483647 || submitted < 0 || submitted > 2147483647 { return 0 }
	if submitted != current { return -1 }
	if current == 2147483647 { return 0 }
	return current + 1
}
