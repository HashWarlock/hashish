module contracts

// The authenticated worker lease changes on replacement. Work is a separate
// session grant and must be checked for every operation, including reads.
pub fn plugin_agent_worker(active bool, worker bool, subject bool, session bool, lease i64, current i64) bool
	ensures
		result == (active && worker && subject && session && lease > 0 && lease == current)
{
	return active && worker && subject && session && lease > 0 && lease == current
}

pub fn plugin_agent_access(bound bool, work bool, approved bool, enabled bool, restart bool, primary bool, issued i64, grant i64) bool
	ensures
		!result || (bound && work && approved && enabled)
		!result || (!restart || primary)
		!result || (issued > 0 && issued == grant)
		result == (bound && work && approved && enabled && (!restart || primary) && issued > 0 && issued == grant)
{
	return bound && work && approved && enabled && (!restart || primary) && issued > 0 && issued == grant
}

// Receipt phases: 0 absent, 1 claimed, 2 answered, 3 apply object replaced,
// 4 restart requested, 5 restart confirmed, 6 interrupted. Only an absent
// receipt may cause dispatch. Holding a receipt confers no authority.
pub fn plugin_agent_resume(live bool, same bool, phase int, apply bool, restart bool) int
	ensures
		result >= -1 && result <= 6
		(result == 0) == (live && same && phase == 0 && !(apply && restart))
		result < 0 || (live && same && phase == result)
		result != 3 || apply
		(result != 4 && result != 5) || restart
		phase != 1 || result != 0
{
	if !live || !same || phase < 0 || phase > 6 || (apply && restart) { return -1 }
	if phase == 3 && !apply { return -1 }
	if (phase == 4 || phase == 5) && !restart { return -1 }
	return phase
}

// A transition is valid only for the exact durable state read under the
// writer lock. There is no transition back to absent or to a fresh claim.
pub fn plugin_agent_transition(live bool, same bool, actual int, expected int, next int, apply bool, restart bool) bool
	ensures
		!result || (live && same && actual == expected)
		!result || (next > actual && next <= 6)
		!result || next != 1 || actual == 0
		!result || next != 3 || (apply && actual == 1)
		!result || next != 4 || (restart && actual == 1)
		!result || next != 5 || (restart && actual == 4)
		!result || (actual == 0 || actual == 1 || actual == 4)
		result == (live && same && actual == expected && !(apply && restart) && ((actual == 0 && next == 1) || (actual == 1 && (next == 2 || (apply && next == 3) || (restart && next == 4) || next == 6)) || (restart && actual == 4 && (next == 5 || next == 6))))
{
	if !live || !same || actual != expected || (apply && restart) { return false }
	if actual == 0 { return next == 1 }
	if actual == 1 {
		return next == 2 || (apply && next == 3) || (restart && next == 4) || next == 6
	}
	return restart && actual == 4 && (next == 5 || next == 6)
}

// A pending restart has four outcomes: invalid, wait, inspect the new
// supervisor's receipt, or time out. None sends another restart request.
pub fn plugin_agent_restart(origin i64, started i64, sent i64, now i64) int
	ensures
		result >= -1 && result <= 2
		result < 0 || (origin > 0 && started >= origin && sent >= origin && now >= sent && now >= started)
		result != 0 || (started == origin && now - sent < 120000)
		result != 1 || (started > origin && started >= sent && started - sent < 120000)
		result != 2 || (now - sent >= 120000 && (started == origin || started - sent >= 120000))
		(origin <= 0 || started < origin || sent < origin || now < sent || now < started || (started != origin && started < sent)) == (result == -1)
{
	if origin <= 0 || started < origin || sent < origin || now < sent || now < started { return -1 }
	if started == origin {
		if now - sent >= 120000 { return 2 }
		return 0
	}
	if started < sent { return -1 }
	if started - sent >= 120000 { return 2 }
	return 1
}

pub fn plugin_agent_confirm(live bool, pending bool, receipt bool, origin i64, from i64, started i64, reported i64) bool
	ensures
		result == (live && pending && receipt && origin > 0 && origin == from && started > origin && started == reported)
{
	return live && pending && receipt && origin > 0 && origin == from && started > origin && started == reported
}

// A released control object is distinct from a failed build. A transport
// loss or terminated worker cannot claim the mutation succeeded.
pub fn plugin_agent_outcome(live bool, apply bool, released bool, replied bool) int
	ensures
		result == 2 || result == 3 || result == 6
		(result == 2) == (live && replied && !released)
		(result == 3) == (live && apply && released && !replied)
		live || result == 6
{
	if live && replied && !released { return 2 }
	if live && apply && released && !replied { return 3 }
	return 6
}

// A configuration report exposes a boolean policy lock only. Every
// server and every opaque setting is represented by presence alone.
pub fn plugin_agent_visible(policy bool, is_lock bool, boolean bool) bool
	ensures
		result == (policy && is_lock && boolean)
{
	return policy && is_lock && boolean
}

pub fn plugin_agent_page(named bool, match_name bool, kept int) bool
	ensures
		result == ((!named || match_name) && kept >= 0 && kept < 20)
{
	return (!named || match_name) && kept >= 0 && kept < 20
}
