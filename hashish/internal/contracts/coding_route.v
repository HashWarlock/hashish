module contracts

// A conversation is an opaque, canonical decimal key. Its digits can
// exceed a safe JSON integer. Only the committed entry is converted.
pub fn coding_key(length int, nonzero bool, decimal bool) bool
	ensures
		result == (length >= 1 && length <= 20 && nonzero && decimal)
{
	return length >= 1 && length <= 20 && nonzero && decimal
}

pub fn coding_entry(value i64, canonical bool) bool
	ensures
		result == (canonical && value >= 1 && value <= 9007199254740991)
{
	return canonical && value >= 1 && value <= 9007199254740991
}

// The outer page can have resolved a new destination while the previous
// conversation is still drawn. Never reveal an entry by number alone.
pub fn coding_reveal(message bool, target bool, session bool, app bool, conversation bool,
	drawn i64, resolved i64) i64
	ensures
		result == 0 || (result == drawn && drawn == resolved)
		result >= 0 && result <= 9007199254740991
		(result > 0) == (message && target && session && app && conversation && drawn == resolved
			&& drawn > 0 && drawn <= 9007199254740991)
{
	if !message || !target || !session || !app || !conversation || drawn != resolved { return 0 }
	return if coding_entry(drawn, true) { drawn } else { i64(0) }
}

// Dialog completions arrive asynchronously. A stale close cannot
// dismiss a different confirmation presented while it was waiting.
pub fn coding_dismiss(open bool, same bool) bool
	ensures
		result == (open && same)
{
	return open && same
}
