module contracts

// A form submission has its own slot after the final live switch.
pub fn switch_slot(count int, index int, make bool) int
	ensures
		result >= -1
		result == -1 || (result >= 0 && result <= count && result <= 256)
		result == -1 || ((result == count) == make)
		(result >= 0) == (count > 0 && count <= 256 && (make || (index >= 0 && index < count)))
{
	if count <= 0 || count > 256 { return -1 }
	if make { return count }
	return if index >= 0 && index < count { index } else { -1 }
}

// Work belongs to the machine grant. Access to the settings object
// cannot grant the authority to execute a plugin operation.
pub fn switched_access(permitted bool, plugin_operation bool, work bool, management_write bool, admin bool) bool
	ensures
		result == (permitted && (!plugin_operation || work) && (!management_write || admin))
		!result || !plugin_operation || work
		!result || !management_write || admin
{
	return permitted && (!plugin_operation || work) && (!management_write || admin)
}

// Form data can select declared rows only. Reject duplicate and unknown
// names as a unit and retain the existing draft on failure.
pub fn switch_choices(count int, selected int, matched int, open bool, enabled bool) bool
	ensures
		result == (count >= 1 && count <= 256 && selected >= 0 && selected <= count
			&& selected == matched && open && enabled)
		!result || (open && enabled && selected == matched && selected <= 256)
{
	return count >= 1 && count <= 256 && selected >= 0 && selected <= count && selected == matched && open && enabled
}
