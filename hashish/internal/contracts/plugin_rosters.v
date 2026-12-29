module contracts

// A replacement registration in the same scope cannot publish a reply
// prepared by the preceding registration. The first sync can be empty.
pub fn plugin_roster_turn(registered bool, generation bool, synced bool, verify bool) bool
	ensures
		result == (registered && generation && (!verify || synced))
		!result || (registered && generation)
		!result || !verify || synced
{
	return registered && generation && (!verify || synced)
}

// An inactive source retains the ability to edit existing grants and
// block inheritance. An existing None is a block, never a prior grant.
pub fn plugin_roster_grant(roster bool, verified bool, block bool, granted bool) bool
	ensures
		result == (!roster || verified || block || granted)
		!roster || verified || block || granted || !result
{
	return !roster || verified || block || granted
}

pub fn plugin_roster_suspend(managed bool, active bool) bool
	ensures
		result == (managed && !active)
		!result || managed
{
	return managed && !active
}

// A scope can retire only the non-owner identities it created and only
// after every enrollment, even in another organization, has ended.
pub fn plugin_roster_retire(machine bool, owner bool, maker bool, retained bool) bool
	ensures
		result == (!machine && !owner && maker && !retained)
		!result || (!owner && !machine)
		!result || !retained
{
	return !machine && !owner && maker && !retained
}

pub fn plugin_roster_map(exists bool, machine bool) bool
	ensures
		result == (exists && !machine)
		!result || !machine
{
	return exists && !machine
}
