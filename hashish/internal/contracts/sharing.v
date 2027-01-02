module contracts

// 0 denied, 1 attached but empty, 2 may compute. A target's item-only
// grant cannot be used to enumerate the containing workspace.
pub fn sharing_admit(present bool, preview bool, manager bool, item bool, available bool, entered bool, shares bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!present || (preview && !manager))
		result != 2 || (!item || (available && (entered || shares)))
		result != 1 || (item && (!available || (!entered && !shares)))
{
	if !present || (preview && !manager) { return 0 }
	if item && (!available || (!entered && !shares)) { return 1 }
	return 2
}

// A dead session has no row. An unseen live one has no label.
pub fn sharing_session(live bool, visible bool) int
	ensures
		(result == 0) == !live
		(result == 1) == (live && !visible)
		(result == 2) == (live && visible)
{
	if !live { return 0 }
	return if visible { 2 } else { 1 }
}

// Distinguish what was set from what the item grants after its cap.
pub fn sharing_set(elevated bool, stored int, effective int) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (effective < 1 || effective > 4)
		result == 0 || !elevated || result == 4
		result == 0 || elevated || stored < 1 || stored > 4 || result == stored
		result == 0 || elevated || (stored >= 1 && stored <= 4) || result == effective
{
	if effective < 1 || effective > 4 { return 0 }
	if elevated { return 4 }
	if stored > 0 && stored <= 4 { return stored }
	return effective
}

pub fn sharing_opens(agent bool, item bool, direct bool, member bool, home bool) bool
	ensures
		result == (!agent && (!item || direct || member || home))
{
	return !agent && (!item || direct || member || home)
}

pub fn sharing_nearer(visible bool, depth int, best int, earlier bool) bool
	ensures
		result == (visible && depth >= 0 && (depth < best || (depth == best && earlier)))
{
	return visible && depth >= 0 && (depth < best || (depth == best && earlier))
}

pub fn sharing_loses(manager bool, before int, after int) bool
	ensures
		result == (manager && before >= 1 && before <= 4 && after == 0)
{
	return manager && before > 0 && before <= 4 && after == 0
}

// 0 ignore, 1 patch by key, 2 rebuild membership and dependencies.
pub fn sharing_route(structural bool, label bool, shown bool, setter bool) int
	ensures
		(result == 2) == structural
		(result == 1) == (!structural && label && (shown || setter))
		(result == 0) == (!structural && (!label || (!shown && !setter)))
{
	if structural { return 2 }
	if label && (shown || setter) { return 1 }
	return 0
}

// 0 deny, 1 redact, 2 reuse, 3 patch, 4 rebuild.
pub fn sharing_refresh(valid bool, admission int, reset bool, changed bool, patch bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!valid || (admission != 1 && admission != 2))
		(result == 1) == (valid && admission == 1)
		(result == 2) == (valid && admission == 2 && !reset && !changed && !patch)
		(result == 3) == (valid && admission == 2 && !reset && !changed && patch)
		(result == 4) == (valid && admission == 2 && (reset || changed))
{
	if !valid || (admission != 1 && admission != 2) { return 0 }
	if admission == 1 { return 1 }
	if reset || changed { return 4 }
	return if patch { 3 } else { 2 }
}
