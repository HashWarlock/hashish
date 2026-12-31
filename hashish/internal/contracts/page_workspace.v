module contracts

// WorkspaceSettings, KindGroups, useSheetActions and OpensWith choices in
// Pi Things (MIT, docs/vroom/PI-LICENSE). Every permission comes from the
// current trusted snapshot. A menu decision is never a write credential.
pub fn place_manage(present bool, allowed bool, asked bool, enabled bool) bool
	ensures
		result == (present && allowed && asked && enabled)
{
	return present && allowed && asked && enabled
}

pub fn place_parent_action(child bool, parent_move bool, moving bool, share bool) bool
	ensures
		result == (child && parent_move && (!moving || share))
{
	return child && parent_move && (!moving || share)
}

pub fn place_owner(present bool, root bool, person bool, owner bool) bool
	ensures
		result == (present && root && person && owner)
{
	return present && root && person && owner
}

// A currently selected unlisted application remains visible. Things
// never offer applications and require at least two views.
pub fn place_choice(thing bool, views int, app bool, listed bool, selected bool) bool
	ensures
		result == ((!app && views > 0 && (!thing || views > 1)) || (app && !thing && (listed || selected)))
{
	if app { return !thing && (listed || selected) }
	return views > 0 && (!thing || views > 1)
}

pub fn place_applies(admitted bool, hidden bool) bool
	ensures
		result == (admitted && !hidden)
{
	return admitted && !hidden
}

// 0 omit, 1 shown, 2 local but not in effect, 3 disabled here.
pub fn place_row(omit bool, local bool, hidden bool, single bool, effective bool) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == (!omit && !local && hidden)
		(result == 2) == (!omit && local && single && !effective)
		(result == 1) == (!omit && (local || !hidden) && (!single || effective))
		!omit || result == 0
{
	if omit { return 0 }
	if !local && hidden { return 3 }
	if !single || effective { return 1 }
	if local { return 2 }
	return 0
}

pub fn place_row_open(admitted bool, direct bool, views bool) bool
	ensures
		result == (admitted && (direct || views))
{
	return admitted && (direct || views)
}

pub fn place_row_rename(local bool, admitted bool, rename bool) bool
	ensures
		result == (local && admitted && rename)
{
	return local && admitted && rename
}

pub fn place_row_change(local bool, fixed bool, kept bool, places bool, move bool, moving bool, admitted bool, share bool) bool
	ensures
		result == (local && !fixed && !kept && places && move && (!moving || (admitted && share)))
{
	return local && !fixed && !kept && places && move && (!moving || (admitted && share))
}

pub fn place_row_override(local bool, hidden bool, single bool, make bool) bool
	ensures
		result == (!local && !hidden && single && make)
{
	return !local && !hidden && single && make
}

// Enabling an inherited row is distinct from disabling it. Never offer
// Hide while the device policy is loading or a seed is locked.
pub fn place_row_hide(local bool, hide bool, places bool, ready bool, locked bool) bool
	ensures
		result == (!local && hide && places && ready && !locked)
{
	return !local && hide && places && ready && !locked
}

pub fn place_row_more(anchored bool, direct bool, admitted bool, any_action bool) bool
	ensures
		result == ((!anchored && (direct || admitted)) || any_action)
{
	return (!anchored && (direct || admitted)) || any_action
}

// Start one write for a particular action. Only explicit opener changes
// may supersede an earlier selection. A stale selection cannot publish.
pub fn place_start(live bool, top bool, eligible bool, busy bool, picker bool) bool
	ensures
		result == (live && top && eligible && (!busy || picker))
{
	return live && top && eligible && (!busy || picker)
}

// 0 discard, 1 retry, 2 done, 3 return to the authorized parent.
pub fn place_finish(current bool, live bool, aborted bool, ok bool, removal bool, parent bool) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == (current && live && !aborted && ok && removal && parent)
		(result == 1) == (current && live && !aborted && !ok)
		(result == 2) == (current && live && !aborted && ok && !removal)
		current || result == 0
		live || result == 0
		!aborted || result == 0
{
	if !current || !live || aborted { return 0 }
	if !ok { return 1 }
	if !removal { return 2 }
	if parent { return 3 }
	return 0
}
