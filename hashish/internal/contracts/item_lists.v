module contracts

// Audience 1 all, 2 people, 3 agents. Zero is a kind without that tick.
pub fn list_tick(rank int, need int, audience int, worker bool) bool
	ensures
		result == (need >= 1 && need <= rank && rank <= 4 && (audience == 1 || (audience == 2 && !worker) || (audience == 3 && worker)))
{
	if need < 1 || rank < need || rank > 4 { return false }
	return audience == 1 || (audience == 2 && !worker) || (audience == 3 && worker)
}

// Filter 0 any, 1 local, 2 inherited. Result 0 absent, 1 shown, 2 hidden here.
pub fn list_candidate(on_path bool, here bool, visible bool, parent bool, hide bool, filter int, selected bool) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (on_path && selected && (filter == 0 || (filter == 1 && here) || (filter == 2 && !here)))
		result != 2 || (!visible && !here && parent && hide)
		result != 1 || visible
		!on_path || !selected || filter != 0 || !visible || result == 1
{
	if !on_path || !selected || (filter != 0 && filter != (if here { 1 } else { 2 })) { return 0 }
	if visible { return 1 }
	if !here && parent && hide { return 2 }
	return 0
}

pub fn list_share(candidate int, permission bool, rank int) bool
	ensures
		result == (candidate == 1 && permission && rank == 4)
{
	return candidate == 1 && permission && rank == 4
}

// Return 0 omit, 1 management metadata only, 2 tick-bearing row.
// A hidden row describes access after Show. It never authorizes dispatch.
pub fn list_exposure(candidate int, opens bool, any_ticks bool, management bool, here bool, places bool, move bool, hide bool, shares bool, fixed bool, kept bool) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (any_ticks && (candidate == 1 || (candidate == 2 && !here && hide)))
		result != 1 || (!opens && management && ((places && here && !fixed && !kept && move) || (places && !here && hide) || (candidate == 1 && shares)))
		result != 2 || opens
		candidate != 1 || !any_ticks || !opens || result == 2
{
	if !any_ticks || (candidate != 1 && (candidate != 2 || here || !hide)) { return 0 }
	if opens { return 2 }
	if !management { return 0 }
	if places && ((here && move && !fixed && !kept) || (!here && hide)) { return 1 }
	if candidate == 1 && shares { return 1 }
	return 0
}

// 0 denied, 1 here, 2 above, 3 hidden. Inert paths are only returned to
// readers explicitly admitted to this item at its own home.
pub fn list_placement(exposure int, present bool, home bool, hidden bool, under_ok bool) int
	ensures
		result >= 0 && result <= 3
		result == 0 || (under_ok && (exposure == 1 || exposure == 2))
		present || result == 0 || (result == 1 && home && !hidden && exposure == 2)
		result != 2 || (present && !home && !hidden)
		result != 3 || (present && !home && hidden)
{
	if !under_ok || exposure < 1 || exposure > 2 { return 0 }
	if !present && (!home || hidden || exposure != 2) { return 0 }
	if hidden { return if home { 0 } else { 3 } }
	return if home { 1 } else { 2 }
}

pub fn list_label(local bool, on_path bool, root bool, named bool) int
	ensures
		(result == 0) == local
		(result == 1) == (!local && (!on_path || !named))
		(result == 2) == (!local && on_path && named && root)
		(result == 3) == (!local && on_path && named && !root)
{
	if local { return 0 }
	if !on_path || !named { return 1 }
	if root { return 2 }
	return 3
}

// 0 ignore, 1 reevaluate one row, 2 rebuild paths and access.
pub fn list_route(structural bool, affects_path bool, matches bool, shape bool) int
	ensures
		(result == 0) == (!structural && (!affects_path || !matches))
		(result == 1) == (!structural && affects_path && matches && !shape)
		(result == 2) == (structural || (affects_path && matches && shape))
{
	if structural { return 2 }
	if !affects_path || !matches { return 0 }
	return if shape { 2 } else { 1 }
}

// 0 deny, 1 current, 2 patch, 3 rebuild. Check the session on cache hits too.
pub fn list_refresh(active bool, authorized bool, reset bool, access_changed bool, dirty bool) int
	ensures
		(result == 0) == (!active || !authorized)
		(result == 1) == (active && authorized && !reset && !access_changed && !dirty)
		(result == 2) == (active && authorized && !reset && !access_changed && dirty)
		(result == 3) == (active && authorized && (reset || access_changed))
{
	if !active || !authorized { return 0 }
	if reset || access_changed { return 3 }
	if dirty { return 2 }
	return 1
}
