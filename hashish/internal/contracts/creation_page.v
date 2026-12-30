module contracts

// A management-only or hidden row never supplies the configuration
// used by a new item. Result 1 is inherited and 2 is local.
pub fn page_effect(readable bool, hidden bool, local bool) int
	ensures
		(result == 0) == (!readable || hidden)
		(result == 1) == (readable && !hidden && !local)
		(result == 2) == (readable && !hidden && local)
{
	if !readable || hidden { return 0 }
	return if local { 2 } else { 1 }
}

// 1 create an override, 2 remove it, 3 show an inherited value.
pub fn page_setting(action int, local bool, offered bool, fixed bool, move bool, hide bool, places bool) bool
	ensures
		result == ((action == 1 && offered && !local) || (action == 2 && local && !fixed && move && places) || (action == 3 && hide && places))
{
	if action == 1 { return offered && !local }
	if action == 2 { return local && !fixed && move && places }
	return action == 3 && hide && places
}

// The menu can only narrow the signed Make result. Unknown inheritance
// hides override offers, independently of any title or recommendation.
pub fn page_offer(offered bool, selected bool, workspace bool, declared bool, single bool, known bool) int
	ensures
		result >= 0 && result <= 3
		result == 0 || (offered && selected)
		(result == 1) == (offered && selected && workspace)
		(result == 2) == (offered && selected && !workspace && declared && !single)
		(result == 3) == (offered && selected && !workspace && declared && single && known)
{
	if !offered || !selected { return 0 }
	if workspace { return 1 }
	if !declared { return 0 }
	if !single { return 2 }
	return if known { 3 } else { 0 }
}

pub fn page_section(matches bool, recommended bool, place bool, grouped bool, searching bool, folded bool) int
	ensures
		result >= 0 && result <= 4
		(result == 1) == (matches && recommended)
		(result == 2) == (matches && !recommended && place)
		(result == 3) == (matches && !recommended && !place && (searching || (!grouped && !folded)))
		(result == 4) == (matches && !recommended && !place && !searching && !grouped && folded)
{
	if !matches { return 0 }
	if recommended { return 1 }
	if place { return 2 }
	if searching { return 3 }
	if grouped { return 0 }
	return if folded { 4 } else { 3 }
}

pub fn page_prior_read(same_instance bool, same_serial bool, same_generation bool, same_reader bool, clock_ok bool) bool
	ensures
		result == (same_instance && same_serial && same_generation && same_reader && clock_ok)
{
	return same_instance && same_serial && same_generation && same_reader && clock_ok
}
