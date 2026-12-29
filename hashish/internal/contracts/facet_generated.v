module contracts

// A recipe belongs to one existing entry. A plugin cannot register it,
// redirect another entry or select arbitrary output paths.
pub fn fixture_recipe(known bool, kind bool, duplicate bool, count int, sources int) bool
	ensures
		result == (known && kind && !duplicate && count >= 0 && count < 64
			&& sources >= 0 && sources <= 64)
		!result || (known && !duplicate)
		count < 64 || !result
		sources <= 64 || !result
{
	return known && kind && !duplicate && count >= 0 && count < 64
		&& sources >= 0 && sources <= 64
}

// Additional inputs must be explicitly named files. Reject case aliases,
// paths inside the SDK or checkout tree and installed dependencies.
pub fn fixture_recipe_source(safe bool, reserved bool, repeated bool, alias bool) bool
	ensures
		result == (safe && !reserved && !repeated && !alias)
		!alias || !result
		!result || (safe && !reserved)
{
	return safe && !reserved && !repeated && !alias
}

// Generated source consumes the same file and byte budget as disk inputs.
// Reject an empty output, an embedded NUL, or an invalid UTF-8 sequence.
pub fn fixture_render_budget(files int, remaining int, size int, text bool) int
	ensures
		result == -1 || (result >= 0 && result < remaining && result < 4194304)
		(result >= 0) == (files >= 0 && files < 512 && remaining <= 4194304
			&& size > 0 && size <= 65536 && size <= remaining && text)
		result < 0 || result + size == remaining
		text || result == -1
{
	if size <= 0 { return -1 }
	return fixture_input_budget(files, remaining, size, true, text)
}

// -1 rejects a changed or unrecorded build. 0 copies an ordinary entry.
// 1 substitutes the exact in-memory output approved for that entry.
pub fn fixture_render_use(approved bool, prepared bool, present bool, same bool, bound bool) int
	ensures
		result >= -1 && result <= 1
		(result == 0) == (approved && !prepared)
		(result == 1) == (approved && prepared && present && same && bound)
		!prepared || (present && same && bound) || result == -1
		approved || result == -1
{
	if !approved { return -1 }
	if !prepared { return 0 }
	if !present || !same || !bound { return -1 }
	return 1
}
