module contracts

// Scope for a configuration edit. Zero rejects it, one changes the session
// default, two the named conversation, three both in one transaction.
pub fn session_choice_scope(defaultable bool, target bool, main bool, listed bool, registered bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (!target && defaultable)
		(result == 3) == (target && main && defaultable)
		(result == 2) == (target && (main || listed || registered) && !(main && defaultable))
		result == 0 || !target || main || registered || listed
{
	if !target {
		if defaultable { return 1 }
		return 0
	}
	if main && defaultable { return 3 }
	if main || listed || registered { return 2 }
	return 0
}

// A reset on a subagent copies the default at the time of this edit.
// Zero means unset, one means explicit null, two a supplied model,
// and three a snapshot of the current default.
pub fn session_model_source(registering bool, registered bool, supplied bool, has_default bool) int
	ensures
		result >= 0 && result <= 3
		(result == 2) == supplied
		(result == 3) == (!supplied && has_default && (registering || registered))
		(result == 0) == (registering && !supplied && !has_default)
{
	if supplied { return 2 }
	if (registered || registering) && has_default { return 3 }
	if registering { return 0 }
	return 1
}

pub fn session_register_agent(main bool, reserved bool, registered bool, taken bool) bool
	ensures
		result == (!main && !reserved && !registered && !taken)
{
	return !main && !reserved && !registered && !taken
}

pub fn session_archive_choice(listed bool, main bool, archived bool, hide bool, taken bool) bool
	ensures
		result == (listed && !main && (hide || !archived || !taken))
{
	return listed && !main && (hide || !archived || !taken)
}

pub fn session_end_choice(main bool, registered bool, whole bool, present bool, ended bool) bool
	ensures
		result == (!main && !registered && ((whole && !present) || (!whole && ended)))
{
	if main || registered { return false }
	if whole { return !present }
	return ended
}

pub fn session_choice_commit(live bool, same bool, authorized bool, matches bool, worker bool, defaults_changed bool) bool
	ensures
		result == (live && same && authorized && matches && !(worker && defaults_changed))
{
	return live && same && authorized && matches && (!worker || !defaults_changed)
}

pub fn session_folder_precedes(at i64, prior i64, text_order int) bool
	ensures
		result == (at > prior || (at == prior && text_order > 0))
{
	if at == prior { return text_order > 0 }
	return at > prior
}

// Rank counts strictly newer entries other than this same path.
pub fn session_remember_folder(person bool, machine bool, at i64, last i64, rank int) bool
	ensures
		result == (person && machine && at >= 0 && at <= 9007199254740991 && last >= -1 && at > last && rank >= 0 && rank < 5)
{
	return person && machine && at >= 0 && at <= 9007199254740991 && last >= -1 && at > last && rank >= 0 && rank < 5
}

pub fn session_link_choice(scope bool, agent bool, conversation bool, by_agent bool, matched bool) bool
	ensures
		result == (scope && agent && (conversation == by_agent) && matched)
{
	return scope && agent && conversation == by_agent && matched
}
