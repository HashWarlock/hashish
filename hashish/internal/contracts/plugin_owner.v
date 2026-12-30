module contracts

// The host supplies the authenticated subject and refreshes the issuing
// grant for each operation. Neither is part of a member's JSON request.
pub fn panel_admit(person bool, same bool, live bool, holders int) bool
	ensures
		result == (person && same && live && holders >= 0 && holders < 256)
{
	return person && same && live && holders >= 0 && holders < 256
}

pub fn panel_member(open bool, issued i64, grant i64, attached bool) bool
	ensures
		result == (open && issued > 0 && issued == grant && attached)
{
	return attached && control_authority(open, issued, grant)
}

// Sharing a window never leaks a previous owner's cursor. The last
// release resets it. A live window grows only on a watched list.
pub fn panel_window(current int, live bool, more bool) int
	ensures
		result >= 200 && result <= 1024
		live || result == 200
		!live || current < 200 || current > 1024 || result >= current
		!live || current < 200 || current > 1024 || more || result == current
		!live || !more || current < 200 || current > 824 || result == current + 200
		!live || !more || current <= 824 || current > 1024 || result == 1024
{
	if !live || current < 200 || current > 1024 { return 200 }
	if !more { return current }
	if current > 824 { return 1024 }
	return current + 200
}

// A base value may be followed by the live object and by its ordered
// lists. Multiple holders of a list share the same attachment.
pub fn panel_observers(active bool, core bool, primary bool, secondary bool) int
	ensures
		result >= 0 && result <= 3
		active || result == 0
		(result > 0) == (active && (core || primary || secondary))
{
	if !active { return 0 }
	mut n := 0
	if core { n++ }
	if primary { n++ }
	if secondary { n++ }
	return n
}

// Only report changes to observed members. Ending the last subscription
// discards its prior value, so the next watch gets an initial result.
pub fn panel_emit(live bool, watched bool, known bool, same bool) bool
	ensures
		result == (live && watched && (!known || !same))
{
	return live && watched && (!known || !same)
}

pub fn panel_document(admitted bool, listed bool, supported bool, topic bool, present bool) bool
	ensures
		result == (admitted && listed && supported && (!topic || present))
{
	return admitted && listed && supported && (!topic || present)
}

// An explicit "leave others" can waive a suggested group, never a
// mandatory dependency, an unknown identity, a lock or a stale write.
pub fn panel_switch(live bool, expected int, actual int, names int, refusals int, more int, leave bool) bool
	ensures
		!result || (live && expected >= 0 && expected == actual && actual < 2147483647)
		!result || (names >= 1 && names <= 256 && refusals == 0)
		!result || (more >= 0 && (more == 0 || leave))
		result == (live && expected >= 0 && expected == actual && actual < 2147483647 && names >= 1 && names <= 256 && refusals == 0 && more >= 0 && (more == 0 || leave))
{
	if !live || expected < 0 || actual != expected || actual >= 2147483647 { return false }
	return names >= 1 && names <= 256 && refusals == 0 && more >= 0 && (more == 0 || leave)
}

pub fn panel_record(live bool, previous int, returned int, observed int) bool
	ensures
		result == (live && previous >= 0 && returned > previous && returned == observed)
{
	return live && previous >= 0 && returned > previous && returned == observed
}

pub fn panel_prepare(live bool, supervised bool, ready bool, problems int, pending bool) bool
	ensures
		result == (live && supervised && ready && problems == 0 && !pending)
{
	return live && supervised && ready && problems == 0 && !pending
}

// A pending restart belongs to exactly one holder. Only the transport's
// post-reply hook may consume it. A lost reply cancels the restart.
pub fn panel_restart(live bool, holder i64, pending i64, token i64, outstanding i64, sent bool) bool
	ensures
		result == (live && holder > 0 && holder == pending && token > 0 && token == outstanding && sent)
{
	return live && holder > 0 && holder == pending && token > 0 && token == outstanding && sent
}
