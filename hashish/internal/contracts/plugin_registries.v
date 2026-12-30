module contracts

// Decisions for the native Roam facets. Chord supplies the sorted table.
// A binding lives only as long as its original approval and the latest
// host check both allow this exact declaration.
pub fn facet_grant(member bool, active bool, approved bool, issued i64, now i64,
	held i64, current i64, original i64, expires i64) bool
	ensures
		result == (member && active && approved && issued >= 0 && now >= issued
			&& held > 0 && current == held && now < original && now < expires)
		!result || (member && active && approved)
		!result || (held == current && held > 0)
		!result || (now >= issued && now < original && now < expires)
{
	if !member || !active || !approved || issued < 0 || now < issued { return false }
	if held <= 0 || current != held { return false }
	return now < original && now < expires
}

// Registration and replacement are separate operations. A stale ticket
// never gains ownership, even if the previous occupant has left.
pub fn facet_publish(host_only bool, approved bool, current i64, requested i64,
	next i64, count int) bool
	ensures
		result == (!host_only && approved && current >= 0 && requested == current
			&& next > current && next <= 9007199254740991 && count >= 0 && count <= 64)
		!result || (current == requested && next > current)
		!result || (approved && !host_only)
		requested != 0 || !result || current == 0
{
	if host_only || !approved || current < 0 || requested != current { return false }
	if next <= current || next > 9007199254740991 { return false }
	return count >= 0 && count <= 64
}

// 0 skip, 1 insert, 2 replace in place, 3 report and retain.
// Record literals use the last value within a single contribution.
// Command lists report even a repeated key from the same owner.
pub fn facet_key(present bool, local_record bool, last_wins bool,
	silent bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == !present
		(result == 2) == (present && (local_record || last_wins))
		(result == 3) == (present && !local_record && !last_wins && !silent)
		result != 0 || (silent && present)
{
	if !present { return 1 }
	if local_record || last_wins { return 2 }
	if silent { return 0 }
	return 3
}

// Each component class resolves separately. Only the winning override
// may then replace the plain value.
pub fn facet_component(override_pass bool, replaces bool, prior_override bool,
	prior_plain bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (override_pass != replaces)
		(result == 3) == (override_pass == replaces && ((replaces && prior_override) || (!replaces && prior_plain)))
		(result == 2) == (override_pass && replaces && prior_plain && !prior_override)
{
	if override_pass != replaces { return 0 }
	if replaces {
		if prior_override { return 3 }
		if prior_plain { return 2 }
	} else if prior_plain { return 3 }
	return 1
}

pub fn facet_first(present bool, absent bool, report bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!absent && !present)
		(result == 2) == (!absent && present && report)
		!absent || result == 0
{
	if absent { return 0 }
	if !present { return 1 }
	if report { return 2 }
	return 0
}

pub fn facet_busy(total i64, count i64) i64
	ensures
		result >= -1 && result <= 9007199254740991
		(result == -1) == (total < 0 || total > 9007199254740991 || count < 0 || count > 9007199254740991 - total)
		result < 0 || (result >= total && result >= count && result == total + count)
{
	if total < 0 || total > 9007199254740991 || count < 0 { return -1 }
	if count > 9007199254740991 - total { return -1 }
	return total + count
}

pub fn facet_invoke(allowed bool, winner bool, selected i64, live i64, generation i64,
	fresh i64) bool
	ensures
		result == (allowed && winner && selected > 0 && selected == live && generation > 0 && generation == fresh)
		!result || (winner && allowed && live > 0)
		selected == live || !result
		generation == fresh || !result
{
	if !allowed || !winner || selected <= 0 || selected != live { return false }
	return generation > 0 && generation == fresh
}

// A hook that fails must not acquire a disposer. One that completes
// after revocation is disposed immediately, never attached to the link.
pub fn facet_hook(started bool, has_end bool, current bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (started && has_end && current)
		(result == 2) == (started && has_end && !current)
{
	if !started || !has_end { return 0 }
	if !current { return 2 }
	return 1
}

// A ticket can only identify a registration within the same live registry.
// Check before requesting invocation authority and again before release.
pub fn page_entry_live(bound bool, same bool, selected i64, current i64) bool
	ensures
		result == (bound && same && selected > 0 && selected == current)
		!result || (bound && same && current > 0)
{
	return bound && same && selected > 0 && selected == current
}
