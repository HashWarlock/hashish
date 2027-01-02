module contracts

// A single budget covers every directory, including skipped names.
// -1 rejects invalid input. Zero ends a walk or probes for one extra
// completion entry. The caller never adds the probe to its results.
pub fn lookup_remaining(completion bool, scanned int) int
	ensures
		result >= -1 && result <= 20000
		!completion || result <= 5000
		scanned >= 0 || result == -1
		!completion || scanned < 0 || scanned > 5000 || result == 5000 - scanned
		completion || scanned < 0 || scanned > 20000 || result == 20000 - scanned
		!completion || scanned <= 5000 || result == -1
		completion || scanned <= 20000 || result == -1
{
	limit := if completion { 5000 } else { 20000 }
	if scanned < 0 || scanned > limit { return -1 }
	return limit - scanned
}

// 0 withhold, 1 continue, 2 return a partial listing. Losing the
// caller or its lease always wins over an elapsed deadline.
pub fn lookup_state(granted bool, cancelled bool, elapsed_ms i64, left int) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!granted || cancelled || elapsed_ms < 0 || left < 0 || left > 20000)
		result != 1 || (elapsed_ms < 2000 && left > 0)
		result != 2 || (elapsed_ms >= 2000 || left == 0)
{
	if !granted || cancelled || elapsed_ms < 0 || left < 0 || left > 20000 { return 0 }
	if elapsed_ms >= 2000 || left == 0 { return 2 }
	return 1
}

// The result order (including dotted items last) must survive merging
// different sources by descending score. The next score never increases.
pub fn lookup_score(raw int, ceiling int) int
	ensures
		result >= 0 && result <= 100
		(result == 0) == (raw < 1 || raw > 100 || ceiling < 1 || ceiling > 100)
		result == 0 || (result <= raw && result <= ceiling)
		result == 0 || result == raw || result == ceiling
{
	if raw < 1 || raw > 100 || ceiling < 1 || ceiling > 100 { return 0 }
	return if raw < ceiling { raw } else { ceiling }
}

// A budget cut is not a grant. Release requires both admissions and
// the original generation, including when the result is empty.
pub fn lookup_release(active bool, current bool, same_machine bool, held i64, fresh i64,
	cancelled bool, count int) bool
	ensures
		result == (active && current && same_machine && held > 0 && held == fresh
			&& !cancelled && count >= 0 && count <= 20)
		!result || (held == fresh && !cancelled && current)
{
	return !cancelled && count >= 0 && count <= 20 && workspace_release(active, current,
		same_machine, held, fresh)
}

// A host can opt out only with a clean unsupported response. A
// recursive search never accepts link metadata. Validate before adding
// the two untrusted counts or subtracting either from the request.
pub fn lookup_index(completion bool, requested int, entries int, links int, truncated bool,
	unsupported bool) bool
	ensures
		!result || (requested > 0 && requested <= 20000)
		!result || !completion || requested <= 5000
		!result || (entries >= 0 && links >= 0 && entries <= requested && links <= requested - entries)
		!result || completion || links == 0
		!result || !unsupported || (entries == 0 && links == 0 && !truncated)
		result == (requested > 0 && requested <= 20000 && (!completion || requested <= 5000)
			&& entries >= 0 && links >= 0 && entries <= requested && links <= requested - entries
			&& (completion || links == 0) && (!unsupported || (entries == 0 && links == 0 && !truncated)))
{
	if requested <= 0 || requested > 20000 || (completion && requested > 5000) { return false }
	if entries < 0 || links < 0 || entries > requested || links > requested - entries {
		return false
	}
	if !completion && links != 0 { return false }
	return !unsupported || (entries == 0 && links == 0 && !truncated)
}

// A pre-resolved link needs a placed target and exactly one recognized
// kind before the caller can request authorization for that target.
pub fn lookup_resolved(placed bool, file bool, folder bool, folders_only bool) bool
	ensures
		result == (placed && file != folder && (!folders_only || folder))
		!result || (placed && (file || folder))
		!result || !folders_only || folder
{
	return placed && file != folder && (!folders_only || folder)
}
