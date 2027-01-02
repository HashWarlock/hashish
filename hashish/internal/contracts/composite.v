module contracts

// The preparation journal records work with a cleanup obligation. A
// workspace with setup only can pass its answer straight to the commit.
// 0 no setup, 1 setup only, 2 prepare with a durable record.
pub fn composite_phase(workspace bool, preparing bool, cleanup bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == !preparing
		(result == 1) == (workspace && preparing && !cleanup)
		(result == 2) == (preparing && (!workspace || cleanup))
{
	if !preparing { return 0 }
	if workspace && !cleanup { return 1 }
	return 2
}

// Resolve each part against one registration snapshot. Recheck it both
// before calling a hook and before a result becomes visible.
pub fn composite_current(live bool, restored bool, same_room bool, same_items bool, parent_live bool, holds bool, capacity bool, free bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (live && !restored && same_room && same_items && parent_live && holds && capacity && free)
		(result == 1) == (!live || restored)
		(result == 2) == (live && !restored && (!same_room || !same_items))
		result != 3 || (live && !restored && same_room && same_items)
{
	if !live || restored { return 1 }
	if !same_room || !same_items { return 2 }
	if !parent_live || !holds || !capacity || !free { return 3 }
	return 0
}

// A registered workspace can be attributed to a service plugin or an
// existing person. A claimed human identity is never a plugin fallback.
pub fn composite_maker(plugin bool, person bool, present bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (plugin && !person)
		(result == 2) == (!plugin && person && present)
		result == 0 || plugin != person
{
	if plugin == person { return 0 }
	if plugin { return 1 }
	if !present { return 0 }
	return 2
}

// Producer identity and each step's durable representation have to
// agree before a completion job may be created.
pub fn composite_publish(phase int, journal bool, committed bool, notify bool) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (committed && phase >= 0 && phase <= 2 && journal == (phase == 2))
		result != 2 || notify
		result != 1 || !notify
{
	if !committed || phase < 0 || phase > 2 || journal != (phase == 2) { return 0 }
	if notify { return 2 }
	return 1
}

// Registration numbers are local to one live host. A missing entry or
// an entry installed after a restore cannot authorize a captured hook.
pub fn composite_binding(pinned u64, current u64, present bool) bool
	ensures
		result == (present && pinned != 0 && pinned == current)
{
	return present && pinned != 0 && pinned == current
}

// A handler may be revoked after the journal was written but before the
// first call. Only a started hook can require plugin cleanup.
pub fn composite_cleanup(journal bool, started bool, committed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!journal || committed)
		(result == 1) == (journal && !committed && !started)
		(result == 2) == (journal && !committed && started)
{
	if !journal || committed { return 0 }
	if !started { return 1 }
	return 2
}

// The signed path accepts a person from the current session only. A
// caller losing access during preparation gets no details at commit.
pub fn composite_access(signed bool, same_person bool, offered bool, final bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!signed || (same_person && offered))
		(result == 1) == (signed && !same_person)
		(result == 2) == (signed && same_person && !offered && !final)
		(result == 3) == (signed && same_person && !offered && final)
{
	if !signed { return 0 }
	if !same_person { return 1 }
	if offered { return 0 }
	if final { return 3 }
	return 2
}
