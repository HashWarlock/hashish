module contracts

// 0 denied, 1 rows only, 2 worker (may also resolve a definition).
pub fn session_provider_role(server bool, own bool, worker_here bool, visible bool, present bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (server || (own && worker_here))
		(result == 1) == (!server && !(own && worker_here) && ((own && visible) || (!own && present)))
		!(!own && !server) || result != 2
{
	if server || (own && worker_here) { return 2 }
	if (own && visible) || (!own && present) { return 1 }
	return 0
}

// 0 omitted, 1 waiting, 2 ready. A failing provider does not delay
// other accounts. No cached row survives withdrawal or a changed grant.
pub fn session_provider_state(provider bool, use bool, same bool, failed bool, named bool,
	rows bool) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (provider && use && same && !failed)
		(result == 2) == (provider && use && same && !failed && named && rows)
		(result == 1) == (provider && use && same && !failed && (!named || !rows))
{
	if !provider || !use || !same || failed { return 0 }
	if !named || !rows { return 1 }
	return 2
}

pub fn session_provider_listed(state int, pending bool, previously_listed bool) bool
	ensures
		result == (state == 2 && (!pending || previously_listed))
		!result || !pending || previously_listed
{
	return state == 2 && (!pending || previously_listed)
}

pub fn session_provider_dispatch(role int, live bool, listed bool, offered bool, same bool) bool
	ensures
		result == (role == 2 && live && listed && offered && same)
		!result || (same && live)
		role != 1 || !result
{
	return role == 2 && live && listed && offered && same
}
