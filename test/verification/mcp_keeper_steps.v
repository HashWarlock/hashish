module contracts

pub fn keeper_off_overrides_bad_fields() bool
	ensures
		result
{
	return mcp_keeper_entry(true, true, false) == 1 && mcp_keeper_entry(false, true, true) == 0
}

pub fn keeper_override_resolution(local_has bool) bool
	ensures
		result
{
	return mcp_keeper_layer(false, false, true, local_has) == 0
		&& mcp_keeper_layer(true, true, false, local_has) == 3
		&& mcp_keeper_layer(true, false, false, local_has) == 0
		&& mcp_keeper_layer(true, false, true, true) == 2
}

pub fn keeper_device_returns() bool
	ensures
		result
{
	return mcp_keeper_device(true, true, false) == 1 && mcp_keeper_device(true, true, true) == 2
		&& mcp_keeper_device(true, false, true) == 0 && mcp_keeper_device(false, false, false) == 2
}

pub fn keeper_aba(old i64, newer i64) bool
	ensures
		old == newer || result
{
	return !mcp_keeper_current(true, true, old, newer)
}

pub fn keeper_refuse_foreign_life(remove bool, create bool, retire bool) bool
	ensures
		result
{
	return mcp_keeper_action(3, true, false, remove, create, retire) == 0
		&& mcp_keeper_action(3, false, false, remove, create, retire) == 0
		&& mcp_keeper_action(0, true, false, remove, create, retire) == 5
}

pub fn keeper_removal_recreation() bool
	ensures
		result
{
	return mcp_keeper_action(3, true, true, true, false, false) == 0
		&& mcp_keeper_action(3, true, true, true, false, true) == 4
		&& mcp_keeper_action(0, false, false, true, false, false) == 1
		&& mcp_keeper_action(0, false, false, false, true, false) == 2
}
