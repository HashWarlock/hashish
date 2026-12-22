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
		result == ((action == 'move' && fields == 4 && member)
			|| ((action == 'connect' || action == 'disconnect') && fields == 3 && endpoints && !same))
{
	if action == 'move' {
		return fields == 4 && member
	}
	return fields == 3 && endpoints && !same && (action == 'connect' || action == 'disconnect')
}
