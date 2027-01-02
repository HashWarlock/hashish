module contracts

// Only a structured plugin rejection can satisfy a refusal test. A
// transport error or a callback returning successfully must fail it.
pub fn fixture_refused(rejected bool, typed bool, same bool, requested bool, present bool, matches bool) bool
	ensures
		result == (rejected && typed && same && (!requested || (present && matches)))
		!result || (rejected && typed && same)
		!requested || !result || (present && matches)
{
	if !rejected || !typed || !same { return false }
	if !requested { return true }
	return present && matches
}

// A direct fixture action has a bounded argument, a schema check and a
// cancellation point either side of its one invocation. Its result can
// only be released into the same live context.
pub fn fixture_tool_run(found bool, allowed bool, active bool, valid bool, bytes int) bool
	ensures
		result == (found && allowed && active && valid && bytes >= 0 && bytes <= 1048576)
		!result || (allowed && active && valid && found)
{
	if !found || !allowed || !active || !valid { return false }
	return bytes >= 0 && bytes <= 1048576
}

// Capture the effective permission and depth at admission. A stale lease
// cannot forward a method, a signal value or a callback result.
pub fn fixture_kind_access(live bool, signed bool, visible bool, current bool, rank int, depth int) bool
	ensures
		result == (live && signed && visible && current && rank >= 1 && rank <= 4 && depth >= 0 && depth <= 128)
		!result || (signed && visible && current)
		!result || (rank > 0 && depth >= 0)
{
	if !live || !signed || !visible || !current { return false }
	return rank >= 1 && rank <= 4 && depth >= 0 && depth <= 128
}
