module contracts

// 0 deny, 1 use an exact pin, 2 look up metadata. A pin is still subject
// to both host authorization and device source policy.
pub fn source_lookup(grant bool, allowed bool, pinned bool) int
	ensures
		(result == 0) == (!grant || !allowed)
		(result == 1) == (grant && allowed && pinned)
		(result == 2) == (grant && allowed && !pinned)
		result >= 0 && result <= 2
{
	if !grant || !allowed { return 0 }
	if pinned { return 1 }
	return 2
}

// Bound elapsed wall time, retained stdout and discarded stderr separately.
pub fn source_readable(ms i64, diagnostics int, used int, chunk int) bool
	ensures
		result == (ms >= 0 && ms < 30000 && diagnostics >= 0 && diagnostics <= 1048576
			&& used >= 0 && used <= 16777216 && chunk >= 0 && chunk <= 16777216 - used)
		!result || (used + chunk <= 16777216 && used + chunk >= used)
		!result || (ms < 30000 && diagnostics <= 1048576)
{
	if ms < 0 || ms >= 30000 || diagnostics < 0 || diagnostics > 1048576 { return false }
	if used < 0 || used > 16777216 || chunk < 0 { return false }
	return chunk <= 16777216 - used
}

// When a newer offer needs an incompatible host, keep the best fitting one.
pub fn source_take(matches bool, fits bool, found bool, newer bool) bool
	ensures
		result == (matches && fits && (!found || newer))
		!result || (matches && fits)
		!found || !result || newer
{
	return matches && fits && (!found || newer)
}

// Request 0 is unqualified, 1 HEAD, 2 branch and 3 tag. Answer 0 is
// missing, 4 a peeled tag and 5 an ambiguous name that requires a choice.
pub fn source_ref_choice(want int, head bool, branch bool, tag bool, peeled bool) int
	ensures
		result >= 0 && result <= 5
		(result == 1) == (want == 1 && head)
		(result == 5) == (want == 0 && branch && (tag || peeled))
		(result == 2) == (branch && (want == 2 || (want == 0 && !tag && !peeled)))
		(result == 3) == (tag && !peeled && (want == 3 || (want == 0 && !branch)))
		(result == 4) == (peeled && (want == 3 || (want == 0 && !branch)))
		(want >= 0 && want <= 3) || result == 0
{
	if want == 1 {
		if head { return 1 }
		return 0
	}
	if want == 0 && branch && (tag || peeled) { return 5 }
	if (want == 0 || want == 2) && branch { return 2 }
	if want == 0 || want == 3 {
		if peeled { return 4 }
		if tag { return 3 }
	}
	return 0
}

pub fn source_export(mode int, current bool, allowed bool, same bool) bool
	ensures
		result == ((mode == 1 || mode == 2) && current && allowed && same)
		!result || (current && allowed && same)
		mode != 0 || !result
{
	return (mode == 1 || mode == 2) && current && allowed && same
}
