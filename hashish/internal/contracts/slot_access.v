module contracts

// The room shortcut opens the product directory. It may not rely on
// user preferences to grant access to a room or even its listing.
pub fn slot_directory(principal bool, same bool, view bool, read bool) bool
	ensures
		result == (principal && same && view && read)
		read || !result
{
	return principal && view && same && read
}

// Only the actual viewer receives an opaque storage partition, and
// only for products with at least one approved contribution.
pub fn slot_partition(principal bool, same bool, product bool, coding bool, rooms bool) bool
	ensures
		result == (principal && same && product && (coding || rooms))
		!result || (same && principal)
{
	if !product || !principal || !same { return false }
	return coding || rooms
}
