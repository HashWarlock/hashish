module contracts

// A single handle must own publication. Readers may refresh their snapshot,
// but never repair the log or reserve writer IDs.
pub fn journal_access(closed bool, failed bool, writer bool, mutation bool) bool
	ensures
		result == (!closed && !failed && (!mutation || writer))
{
	if closed || failed { return false }
	return !mutation || writer
}

// Retry lock contention or a moving snapshot. A stable corrupt store must
// fail immediately. Attempts are one-based, including the initial read.
pub fn journal_retry(attempt int, busy bool, changed bool) bool
	ensures
		result == (attempt > 0 && attempt < 5 && (busy || changed))
{
	if attempt <= 0 || attempt >= 5 { return false }
	return busy || changed
}

pub fn journal_refresh(previous i64, observed i64, prefix bool, stable bool) bool
	ensures
		result == (prefix && stable && previous >= 0 && observed >= previous
			&& observed <= 9007199254740991)
{
	if !stable || !prefix || previous < 0 || observed < previous { return false }
	return observed <= 9007199254740991
}

// The count excludes main.jsonl. The next action is append sidecar (1),
// flush sidecar (2), sync names (3), append markers (4), flush markers (5)
// or release receipts (6). Impossible or failed states always stop (0).
pub fn journal_phase(total int, appended int, flushed int, names bool, marker bool, synced bool, failed bool) int
	ensures
		result >= 0 && result <= 6
		!failed || result == 0
		result == 0 || (total >= 0 && total <= 255 && appended >= 0 && appended <= total
			&& flushed >= 0 && flushed <= appended)
		(result == 1) == (!failed && total <= 255 && appended >= 0 && appended < total && flushed == 0
			&& !names && !marker && !synced)
		(result == 2) == (!failed && total <= 255 && appended == total && flushed >= 0 && flushed < total
			&& !names && !marker && !synced)
		(result == 3) == (!failed && total >= 0 && total <= 255 && appended == total && flushed == total
			&& !names && !marker && !synced)
		(result == 4) == (!failed && total >= 0 && total <= 255 && appended == total && flushed == total
			&& names && !marker && !synced)
		(result == 5) == (!failed && total >= 0 && total <= 255 && appended == total && flushed == total
			&& names && marker && !synced)
		(result == 6) == (!failed && total >= 0 && total <= 255 && appended == total && flushed == total
			&& names && marker && synced)
{
	if failed || total < 0 || total > 255 || appended < 0 || appended > total || flushed < 0
		|| flushed > appended { return 0 }
	if synced && !marker { return 0 }
	if marker && !names { return 0 }
	if names && flushed < total { return 0 }
	if appended < total {
		if flushed > 0 { return 0 }
		return 1
	}
	if flushed < total { return 2 }
	if !names { return 3 }
	if !marker { return 4 }
	if !synced { return 5 }
	return 6
}

// The accepted prefix can be shorter than the request. A callback for a
// refused batch or for an unconfirmed marker must never escape.
pub fn journal_receipt(phase int, base i64, stored int, index int) i64
	ensures
		result >= 0 && result <= 9007199254740991
		(result > 0) == (phase == 6 && base >= 0 && stored > 0 && stored <= 64
			&& index >= 0 && index < stored && base <= 9007199254740991 - i64(stored))
		result == 0 || result == base + i64(index) + 1
{
	if phase != 6 || base < 0 || stored < 1 || stored > 64 || index < 0 || index >= stored { return 0 }
	if base > 9007199254740991 - i64(stored) { return 0 }
	return base + i64(index) + 1
}

// Reclamation follows confirmation. A callback may have installed another
// batch while the original caller was outside the lock.
pub fn journal_reclaim(usable bool, confirmed bool, actual i64, planned i64, same_files bool) bool
	ensures
		result == (usable && confirmed && same_files && actual == planned
			&& planned >= 0 && planned <= 9007199254740991)
{
	if !usable || !confirmed || !same_files || actual != planned { return false }
	return planned >= 0 && planned <= 9007199254740991
}
