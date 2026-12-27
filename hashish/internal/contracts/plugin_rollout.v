module contracts

// An application publishes one version for all its held rooms. Revision
// zero is the empty host. Only a quiescent group may start a change.
pub fn rollout_begin(revision int, expected int, live int, updating bool, closed bool) bool
	ensures
		result == (revision >= 0 && revision < 2147483647 && expected == revision &&
			live == 0 && !updating && !closed)
{
	if closed || updating || live != 0 || revision != expected { return false }
	return revision >= 0 && revision < 2147483647
}

// A new call must target an idle, registered room. Do not let a call
// observe startup, a partially switched generation or a retired handle.
pub fn rollout_call(revision int, rooms int, index int, busy bool, updating bool, closed bool) bool
	ensures
		result == (revision > 0 && rooms > 0 && rooms <= 8 && index >= 0 &&
			index < rooms && !busy && !updating && !closed)
		!result || (index >= 0 && index < 8)
{
	if closed || updating || busy || revision <= 0 { return false }
	return rooms >= 1 && rooms <= 8 && index >= 0 && index < rooms
}

// Roam deliveryOf, projected to one plugin and facet. A host failure
// blocks the whole step. A failed plugin blocks only that plugin. With no
// hosts a successful build can be delivered to the next host.
pub fn rollout_delivered(shipped bool, built bool, host_failed bool, plugin_failed bool) bool
	ensures
		result == (shipped && built && !host_failed && !plugin_failed)
{
	if !shipped || host_failed { return false }
	return built && !plugin_failed
}

// Return -1 to retain the old generation. Identical healthy handles are
// idempotent. A replacement needs all rooms, including their final grants.
pub fn rollout_revision(revision int, rooms int, ready int, allowed bool, closed bool, same bool) int
	ensures
		(result >= 0) == (revision >= 0 && revision < 2147483647 && rooms >= 1 && rooms <= 8 &&
			ready == rooms && allowed && !closed && (!same || revision > 0))
		result == -1 || (same && result == revision && result > 0) ||
			(!same && result == revision + 1 && result > 0)
		result <= 0 || (ready == rooms && allowed && !closed)
{
	if revision < 0 || revision >= 2147483647 || rooms < 1 || rooms > 8 || ready != rooms ||
		!allowed || closed { return -1 }
	if same {
		if revision == 0 { return -1 }
		return revision
	}
	return revision + 1
}

// The last operation owns cleanup. An idle close takes it immediately.
pub fn rollout_drain(closed bool, live int, updating bool, released bool) bool
	ensures
		result == (closed && live == 0 && !updating && !released)
{
	return live == 0 && closed && !updating && !released
}

// Each additional room can only shorten the host's original grant.
// Zero or an invalid deadline denies publication for the whole group.
pub fn rollout_expiry(earliest i64, original i64, fresh i64) i64
	ensures
		result <= earliest && result <= original && result <= fresh
		result == earliest || result == original || result == fresh
{
	if original < earliest && original <= fresh { return original }
	if fresh < earliest { return fresh }
	return earliest
}
