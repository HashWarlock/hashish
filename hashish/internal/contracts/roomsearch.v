module contracts

// A missing before bound is represented internally by zero. An explicitly
// provided bound must be positive. The broker validates its integer range.
pub fn search_limits(history bool, units int, before int, limit int) bool
	ensures
		result == ((history && units >= 1 && units <= 500 && before >= 0 && limit >= 1 && limit <= 20)
			|| (!history && units >= 0 && units <= 200 && before == 0 && limit >= 1 && limit <= 100))
{
	if units < 0 || before < 0 || limit < 1 { return false }
	if history { return units > 0 && units <= 500 && limit <= 20 }
	return units <= 200 && before == 0 && limit <= 100
}

// Never let a malformed history request silently broaden to a portfolio
// search or a watch. The product always comes from the signed-in host.
pub fn search_shape(query bool, room bool, before bool, since bool) bool
	ensures
		result == ((!before || (room && query)) && !(query && since))
{
	if before && (!room || !query) { return false }
	return !query || !since
}
