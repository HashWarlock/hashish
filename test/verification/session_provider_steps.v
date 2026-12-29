module contracts

fn session_provider_loaded(first bool, pending bool, previously bool) bool
	ensures
		result == (first && (!pending || previously))
{
	state := session_provider_state(true, true, true, false, true, first)
	return session_provider_listed(state, pending, previously)
}

fn session_provider_lost(use bool, failed bool, same bool) bool
	ensures
		result == (use && !failed && same)
{
	role := session_provider_role(false, true, true, false, false)
	state := session_provider_state(true, use, true, failed, true, true)
	listed := session_provider_listed(state, true, true)
	return session_provider_dispatch(role, true, listed, true, same)
}

fn session_provider_guest(own bool, visible bool, present bool, offered bool) bool
	ensures
		!result
{
	role := session_provider_role(false, own, false, visible, present)
	return session_provider_dispatch(role, true, true, offered, true)
}

fn session_provider_restored(ready bool, active bool, revision bool) bool
	ensures
		result == (ready && active && revision)
{
	removed := session_provider_state(true, true, true, true, true, true)
	restored := session_provider_state(true, true, true, false, true, ready)
	offered := session_provider_listed(restored, false, false)
	return !session_provider_listed(removed, true, true)
		&& session_provider_dispatch(2, active, offered, true, revision)
}
