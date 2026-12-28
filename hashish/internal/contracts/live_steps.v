module contracts

// Private response streams have a caller-supplied, JS-safe timestamp.
// A committed row wins even when the live state still refers to it.
pub fn live_visible(phase int, at i64, committed bool) bool
	ensures
		result == ((phase == 1 || phase == 2) && at >= 0 && at <= 9007199254740991 && !committed)
{
	if phase != 1 && phase != 2 { return false }
	return !committed && at >= 0 && at <= 9007199254740991
}

// 0 absent, 1 before the text, 2 after the text. Collapse all the
// visible summary parts into one thought before all other steps.
pub fn live_position(visible bool, thought bool, call bool, text bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!visible || (thought == call))
		(result == 1) == (visible && thought != call && (thought || !text))
		(result == 2) == (visible && call && !thought && text)
{
	if !visible || thought == call { return 0 }
	if call && text { return 2 }
	return 1
}

// A tool selection cannot follow a reused id into another response.
pub fn live_call(visible bool, at i64, selected i64, id_match bool) bool
	ensures
		result == (visible && at == selected && id_match)
{
	return visible && id_match && at == selected
}

// Worker traffic carries a single status bit, never a reasoning payload.
// Only the selected, thinking-enabled initial invocation may emit it.
pub fn live_offer(generation bool, summary bool, named bool, enabled bool) bool
	ensures
		result == (generation && !summary && named && enabled)
{
	return generation && named && enabled && !summary
}

pub fn live_signal(offered bool, exact bool, bound bool, started bool, deltas int, arguments int) bool
	ensures
		result == (offered && exact && bound && !started && deltas == 0 && arguments == 0)
{
	if started || deltas != 0 || arguments != 0 { return false }
	return offered && exact && bound
}

// A new lease, a completed tool round, cancellation, and settlement
// all terminate the old thought, even if the task id is unchanged.
pub fn live_keep(start bool, seen bool, preview bool, arguments bool) bool
	ensures
		result == (start || (seen && (preview || arguments)))
{
	if start { return true }
	return seen && (preview || arguments)
}

// The room is shared. Step metadata is for the submitter only.
pub fn live_view(owner bool, allowed bool, running bool, generation bool, archived bool, until i64, now i64) bool
	ensures
		result == (owner && allowed && running && generation && !archived && now >= 0 && until > now)
{
	if !owner || !allowed || archived { return false }
	return generation && running && now >= 0 && now < until
}
