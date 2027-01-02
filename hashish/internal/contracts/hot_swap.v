module contracts

// An opaque allocation attached to one live facet. The generation
// number is the only data shared between the three native hosts.
@[heap]
pub struct GenerationMark {
pub:
	number int
}

// Server commands may return only from the same live instance that took
// the call. A new offer cannot replace a newer edit, or change the base.
pub fn swap_publish(active bool, installed int, expected int, intact bool, changed int) bool
	ensures
		result == (active && installed > 0 && installed < 2147483647 && installed == expected && intact && changed == 0)
		!result || (installed == expected && changed == 0)
{
	return active && installed > 0 && installed < 2147483647 && installed == expected && intact && changed == 0
}

pub fn swap_reply(live bool, held int, current int, authorized bool) bool
	ensures
		result == (live && held > 0 && held == current && authorized)
		!result || (held == current && live)
{
	return live && held > 0 && held == current && authorized
}

// Exactly one owner drains a retired handler. Publication owns the
// idle case and the final returning call owns the busy case.
pub fn swap_release(retired bool, already_closed bool, calls int) bool
	ensures
		result == (retired && !already_closed && calls == 0)
		!result || calls == 0
{
	return retired && !already_closed && calls == 0
}

// A replacement alone proves nothing. Check a previous retirement in
// each lane, bound total work, and leave a witness after any removal.
pub fn swap_plan(lane int, facets int, groups int, applies int, remaining int) bool
	ensures
		!result || (lane >= 0 && lane <= 2 && facets >= 1 && facets <= 192)
		!result || (groups > 0 && groups <= 64 && applies >= 2 && applies <= 64)
		!result || (remaining >= 1 && remaining <= facets)
		!result || (lane == 2 || groups == 1)
{
	return lane >= 0 && lane <= 2 && facets >= 1 && facets <= 192 && groups > 0
		&& groups <= 64 && (lane == 2 || groups == 1) && applies >= 2 && applies <= 64
		&& remaining > 0 && remaining <= facets
}

// A rejected version is retired too. The next offer must never reuse its
// number. A removed component cannot be revived by a failure report.
pub fn swap_current(current int, offered int, edited bool, failed bool, removed bool) int
	requires
		current >= -1 && current <= 65
		offered >= 0 && offered <= 65
	ensures
		result >= -1 && result <= 65
		!removed || result == -1
		removed || (edited && !failed) || result == current
		removed || !edited || failed || result == offered
{
	if removed { return -1 }
	if edited && !failed { return offered }
	return current
}

// 0 clear, 1 current version missing, 2 repeat collection within the
// handover window, 3 retired version still held. A missing live version
// invalidates the entire measurement, even during a second collection.
pub fn swap_observation(current bool, alive bool, retired int, step int, elapsed_ms i64) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (current && !alive)
		(result == 2) == (!current && alive && retired >= 0 && retired < step && elapsed_ms < 5000)
		(result == 3) == (!current && alive && retired >= 0 && retired < step && elapsed_ms >= 5000)
		result < 2 || (alive && retired < step && !current)
{
	if current && !alive { return 1 }
	if current || !alive || retired < 0 || retired >= step { return 0 }
	if elapsed_ms < 5000 { return 2 }
	return 3
}
