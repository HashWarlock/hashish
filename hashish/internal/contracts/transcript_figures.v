module contracts

// Keep every projected integer exact at the browser boundary. The -1
// sentinel invalidates a calculation without exposing a partial count.
pub fn figure_sum(total i64, amount i64) i64
	ensures
		result >= -1 && result <= 9007199254740991
		(result == -1) == (total < 0 || amount < 0 || total > 9007199254740991
			|| amount > 9007199254740991 - total)
		result < 0 || (result == total + amount && result >= total && result >= amount)
{
	if total < 0 || amount < 0 || total > 9007199254740991 || amount > 9007199254740991 - total {
		return -1
	}
	return total + amount
}

// Only the feed projection honours emptied expansion sizes. Native
// compaction always counts the material actually supplied to the model.
pub fn figure_chars(feed bool, image bool, held i64, actual i64) i64
	requires
		actual >= 0 && actual <= 9007199254740991
	ensures
		result >= 0 && result <= 9007199254740991
		feed || result == actual
		!feed || !image || result == 4800
		!feed || image || held < 0 || held > 9007199254740991 || result == held
		!feed || image || (held >= 0 && held <= 9007199254740991) || result == actual
{
	if !feed { return actual }
	if image { return 4800 }
	if held < 0 || held > 9007199254740991 { return actual }
	return held
}

// Walking backwards. 0 ignores a non-contributing answer, 1 estimates,
// 2 accepts the most recent measurement. A compaction head invalidates
// earlier measurements even for messages which the new head retained.
pub fn figure_message(assistant bool, excluded bool, retained bool, measured i64) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (assistant && excluded)
		(result == 2) == (assistant && !excluded && !retained && measured > 0)
{
	if assistant && excluded { return 0 }
	if assistant && !retained && measured > 0 { return 2 }
	return 1
}

// 0 stops, 1 scans a normal entry, 2 begins a retained interval,
// 3 estimates a retained entry and 4 skips a superseded marker.
pub fn figure_entry(done bool, keeping bool, in_range bool, marker bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (done || (keeping && !in_range))
		(result == 1) == (!done && !keeping && !marker)
		(result == 2) == (!done && !keeping && marker)
		(result == 3) == (!done && keeping && in_range && !marker)
		(result == 4) == (!done && keeping && in_range && marker)
{
	if done || (keeping && !in_range) { return 0 }
	if keeping {
		if marker { return 4 }
		return 3
	}
	if marker { return 2 }
	return 1
}

pub fn figure_known(gap bool, measured bool, marker bool) bool
	ensures
		result == (!gap || measured || marker)
{
	return !gap || measured || marker
}

// An answer reporting a prompt remains the last request across a
// compaction, even when its content is excluded from the next prompt.
pub fn figure_latest(found bool, assistant bool, prompt i64) bool
	ensures
		result == (!found && assistant && prompt > 0)
{
	return !found && assistant && prompt > 0
}

// Compare exact token counts at 80 and 95 percent before rounding.
// Unknown usage or a missing window has no pressure classification.
pub fn figure_pressure(tokens i64, capacity i64) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (tokens >= 0 && tokens <= 9007199254740991 && capacity > 0 && capacity <= 9007199254740991)
		tokens < 0 || tokens > 9007199254740991 || capacity <= 0 || capacity > 9007199254740991
			|| (result == 2) == (tokens * 20 >= capacity * 19)
		tokens < 0 || tokens > 9007199254740991 || capacity <= 0 || capacity > 9007199254740991
			|| (result >= 1) == (tokens * 5 >= capacity * 4)
{
	if tokens < 0 || tokens > 9007199254740991 || capacity <= 0 || capacity > 9007199254740991 { return 0 }
	if tokens * 20 >= capacity * 19 { return 2 }
	if tokens * 5 >= capacity * 4 { return 1 }
	return 0
}

// A handle is scoped to one authorized view. -1 retires it permanently,
// 0 ignores duplicates/deltas, 1 renders a commit, 2 hides stale data.
pub fn figure_frame(retired bool, grant bool, ready bool, visible bool, last i64, next i64) int
	ensures
		result >= -1 && result <= 2
		retired || (result == -1) == (!grant || next < 0)
		!retired || result == 0
		(result == 1) == (!retired && grant && ready && next >= 0 && next >= last && (!visible || next > last))
		(result == 2) == (!retired && grant && next >= 0 && next >= last && !ready && visible)
{
	if retired { return 0 }
	if !grant || next < 0 { return -1 }
	if next < last { return 0 }
	if !ready {
		if visible { return 2 }
		return 0
	}
	if visible && next == last { return 0 }
	return 1
}
