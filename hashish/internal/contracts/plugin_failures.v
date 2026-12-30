module contracts

// Admission uses the authenticated transport actor. A fresh grant number
// invalidates every handle issued under a previous membership.
pub fn failure_owner(active bool, person bool, owner bool, bound i64, current i64) bool
	ensures
		result == (active && person && owner && bound > 0 && bound == current)
{
	return active && person && owner && bound > 0 && bound == current
}

// The web build and load lists have different lifetimes. A page may
// report before the first build or for any script still being served.
pub fn failure_accept(started bool, served bool, duplicate bool) bool
	ensures
		result == ((!started || served) && !duplicate)
{
	return !duplicate && (!started || served)
}

// First publication filters tentative reports. Every subsequent apply
// clears only reports for scripts added, changed or removed this time.
pub fn failure_retain(first bool, served bool, added bool, changed bool, removed bool) bool
	ensures
		result == ((first && served) || (!first && !added && !changed && !removed))
{
	if first { return served }
	return !added && !changed && !removed
}

pub fn failure_visible(retained bool, broken_build bool) bool
	ensures
		result == (retained && !broken_build)
{
	return retained && !broken_build
}

// A worker session can be named "web" or "server". Only session
// entries are passed here. Actions 1 ready, 2 reloaded, 3 runs, 4 exited.
// Result 0 ignore, 1 advance number silently, 2 append as newest,
// 3 replace in place, 4 remove. Zero current denotes no worker.
pub fn failure_worker(op int, current i64, incoming i64, same bool, last bool) int
	ensures
		result >= 0 && result <= 4
		result == 0 || (current >= 0 && incoming > 0 && incoming >= current)
		result == 0 || op == 1 || (incoming == current && current > 0)
		(result == 1) == (op == 1 && current > 0 && incoming >= current && same && last)
		(result == 2) == (op == 1 && current >= 0 && incoming > 0 && incoming >= current && (current == 0 || !same || !last))
		(result == 3) == ((op == 2 || op == 3) && current > 0 && incoming == current && !same)
		(result == 4) == (op == 4 && current > 0 && incoming == current)
{
	if current < 0 || incoming <= 0 || incoming < current { return 0 }
	if op == 1 {
		if current != 0 && same && last { return 1 }
		return 2
	}
	if current != incoming { return 0 }
	if op == 4 { return 4 }
	if (op == 2 || op == 3) && !same { return 3 }
	return 0
}

// One generation per observable change. Never wrap the safe integer
// range of a JavaScript consumer.
pub fn failure_revision(current i64, changed bool) i64
	ensures
		result == -1 || (result >= 0 && result >= current && result <= 9007199254740991)
		result < 0 || (!changed && result == current) || (changed && result > current && result == current + 1)
{
	if current < 0 || current > 9007199254740991 { return -1 }
	if !changed { return current }
	if current == 9007199254740991 { return -1 }
	return current + 1
}

// A failed build does not implicitly grant the prior script. Only a
// still approved previous artifact can outlive its own failed rebuild.
// 0 withhold, 1 unchanged, 2 new, 3 changed, 4 retire.
pub fn failure_script(prior bool, proposed bool, failed bool, approved bool, same bool) int
	ensures
		result >= 0 && result <= 4
		result == 0 || result == 4 || (proposed && approved)
		(result == 1) == (prior && proposed && approved && (same || failed))
		(result == 2) == (!prior && proposed && !failed && approved)
		(result == 3) == (prior && proposed && !failed && approved && !same)
		(result == 4) == (prior && (!proposed || !approved))
{
	if !proposed || !approved {
		if prior { return 4 }
		return 0
	}
	if failed {
		if prior { return 1 }
		return 0
	}
	if !prior { return 2 }
	if same { return 1 }
	return 3
}

// The initial script snapshot can retry once. An apply of a new
// revision or a first mount starts a new attempt sequence.
pub fn failure_attempt(active bool, approved bool, mounted bool, first bool, attempts int) bool
	ensures
		result == (active && approved && !mounted && (attempts == 0 || (first && attempts == 1)))
{
	if !active || !approved || mounted { return false }
	return attempts == 0 || (first && attempts == 1)
}

// Visible web health is bounded even if owners report continuously.
pub fn failure_budget(used int, extra int, maximum int) bool
	ensures
		result == (maximum >= 0 && used >= 0 && used <= maximum && extra >= 0 && extra <= maximum - used)
		!result || extra <= maximum
{
	if maximum < 0 || used < 0 || used > maximum || extra < 0 { return false }
	return extra <= maximum - used
}
