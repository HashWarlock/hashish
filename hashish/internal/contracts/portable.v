module contracts

pub const portable_max_messages = 4096
pub const portable_max_bytes = 4194304

// Every line, including its LF, must fit. Avoid summing untrusted lengths.
pub fn portable_fits(messages int, used int, line int) bool
	ensures
		result == (messages >= 0 && messages <= 4096 && used >= 0 && used <= 4194304
			&& line > 0 && line <= 4194304 - used)
{
	return messages >= 0 && messages <= portable_max_messages && used >= 0
		&& used < portable_max_bytes && line >= 1 && line <= portable_max_bytes - used
}

// 0 invalid, 1 incomplete committed prefix, 2 complete and verified.
// A complete file with a different digest or additional bytes is invalid.
pub fn portable_state(expected int, recovered int, torn bool, matches bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (expected >= 0 && expected <= 4096 && expected == recovered && !torn && matches)
		(result == 1) == (expected <= 4096 && recovered >= 0 && recovered < expected)
{
	if expected > portable_max_messages || recovered < 0 || recovered > expected { return 0 }
	if recovered < expected { return 1 }
	if torn || !matches { return 0 }
	return 2
}
