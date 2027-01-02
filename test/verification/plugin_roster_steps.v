module contracts

// A crash preserves a group's saved role, never its effective
// membership. The caller cannot gain access by using the old row.
fn plugin_roster_restart(grant bool, member bool, owner bool) bool
	ensures
		!result
{
	removed := plugin_roster_suspend(true, false)
	changed := plugin_roster_grant(true, false, false, grant)
	return (member && !removed && changed)
		|| group_edit(3, true, workspace_group_access(true, 3, owner, true, member, true) == 2, false, false)
}

fn plugin_roster_fresh_write(known bool, synced bool, generation bool, verified bool) bool
	ensures
		!result || (known && synced && generation && verified)
{
	active := plugin_roster_turn(known, generation, synced, true)
	return plugin_roster_grant(true, active && verified, false, false)
}

fn plugin_roster_replacement(connected bool, member bool, signed bool) bool
	ensures
		!result
{
	return plugin_roster_turn(connected, false, member, false) && fixture_identity(true, true, true, signed)
}

fn plugin_roster_preserve(machine bool, owner bool, maker bool, other bool) bool
	ensures
		!result || (!machine && !owner && maker && !other)
{
	return plugin_roster_map(true, machine) && plugin_roster_retire(machine, owner, maker, other)
}
