module contracts

// A grant to an agent must name a live non-root session. Owner rows at
// the root are controlled by the owner flag. Zero is an indefinite end.
pub fn session_grant(live bool, target bool, owner_root bool, agent bool, session_live bool,
	now i64, until i64) bool
	ensures
		result == (live && target && !owner_root && (!agent || session_live)
			&& now >= 0 && now <= 9007199254740991 && until <= 9007199254740991 && (until == 0 || until > now))
		!result || !agent || session_live
		!result || until == 0 || now < until
{
	return live && target && !owner_root && (!agent || session_live) && workspace_elevation(now, until)
}

// 0 delete, 1 suspend, 2 active. A clock rollback may suspend a grant
// but must never erase a future grant. Expiry also clears archived rows.
pub fn session_phase(opened i64, until i64, now i64, place bool, party bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (until > 0 && now >= until)
		(result == 2) == (place && party && opened >= 0 && opened <= now
			&& now <= 9007199254740991 && (until == 0 || (now < until && until <= 9007199254740991)))
		result != 2 || place && party
{
	if until > 0 && now >= until { return 0 }
	if !place || !party || opened < 0 || opened > now || !workspace_elevation(now, until) {
		return 1
	}
	return 2
}

// Only a live outside grant holds a session closed. A direct None row
// never cancels the independent temporary Admin granted alongside it.
pub fn session_private(outside bool, live bool, role bool, elevation bool) bool
	ensures
		result == (outside && live && (role || elevation))
		!result || outside && live
{
	return outside && live && (role || elevation)
}

// The same Share check applies to a worker taking back its own grant.
// The answer is rechecked under the Chord writer lock.
pub fn session_withdraw(signed bool, live bool, share bool, opened i64, now i64) bool
	ensures
		result == (signed && live && share && opened >= 0 && opened <= now && now <= 9007199254740991)
		!result || signed && share && now >= opened
{
	return signed && live && share && opened >= 0 && opened <= now && now <= 9007199254740991
}

// 0 no access, 1 an inert ancestor, 2 present. An inert ancestor never
// grants a role, access to session contents or permission to edit.
pub fn session_visibility(live bool, present bool, path bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (live && present)
		(result == 1) == (live && !present && path)
{
	if !live { return 0 }
	if present { return 2 }
	return if path { 1 } else { 0 }
}

// A session reader sees a place label only where they are present.
// 0 hidden, 1 redacted, 2 named, 3 named with Take back.
pub fn session_dock(reader bool, active bool, present bool, share bool) int
	ensures
		result >= 0 && result <= 3
		(result > 0) == (reader && active)
		(result >= 2) == (reader && active && present)
		(result == 3) == (reader && active && present && share)
{
	if !reader || !active { return 0 }
	if !present { return 1 }
	return if share { 3 } else { 2 }
}

pub fn session_move(place bool, parent bool, destination bool, stale bool, cycle bool, same bool) bool
	ensures
		result == (place && parent && destination && !stale && !cycle && !same)
		!result || !cycle && !stale
{
	return place && parent && destination && !stale && !cycle && !same
}

// Count only uses whose workspace-managed group lost its valid scope.
pub fn session_prune(moved bool, managed bool, inside bool) bool
	ensures
		result == (moved && managed && !inside)
{
	return moved && managed && !inside
}

// A zero deadline never wakes the store. For a positive deadline, wait
// in bounded chunks to avoid duration overflow and observe clock changes.
pub fn session_delay(now i64, until i64) i64
	ensures
		result >= -1 && result <= 60000
		(result == -1) == (until <= 0 || now < 0)
		(result == 0) == (until > 0 && now >= until)
		result <= 0 || until > now
{
	if until <= 0 || now < 0 { return -1 }
	if until <= now { return 0 }
	if until - now > 60000 { return 60000 }
	return until - now
}
