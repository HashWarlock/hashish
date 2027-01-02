module contracts

// A transcript grant on its own cannot read prompts, documents or raw entries.
pub fn info_access(live bool, session bool, read bool, configure bool) bool
	ensures
		result == (live && session && read && configure)
		!result || configure
{
	return live && session && read && configure
}

// Zero stands for the initial page. The exclusive boundary must fit
// Durable's safe integer domain, including when the first ID is one.
pub fn info_page(limit int, before i64) bool
	ensures
		result == (limit > 0 && limit <= 200 && before >= 0 && before <= 9007199254740991)
{
	return limit >= 1 && limit <= 200 && before >= 0 && before <= 9007199254740991
}

pub fn info_earlier(after i64, oldest i64, more bool) bool
	ensures
		result == (more && after > 0 && after < 9007199254740991 && oldest > after + 1)
		!result || oldest > after
{
	if !more || after <= 0 || after >= 9007199254740991 { return false }
	return oldest > after + 1
}

// 0 clears the view, 1 shows figures only, 2 requests the entry,
// 3 releases an answer for the same selection and display generation.
pub fn info_disclosure(allowed bool, selected bool, shown bool, answered bool, current bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!allowed || !selected)
		(result == 1) == (allowed && selected && !shown)
		(result == 2) == (allowed && selected && shown && (!answered || !current))
		(result == 3) == (allowed && selected && shown && answered && current)
{
	if !allowed || !selected { return 0 }
	if !shown { return 1 }
	return if answered && current { 3 } else { 2 }
}

// A manual refresh is immediate. Graph notifications settle after 600 ms.
pub fn info_refresh(manual bool, changed bool, elapsed i64) bool
	ensures
		result == (manual || (changed && elapsed >= 600))
{
	if manual { return true }
	return changed && elapsed >= 600
}

// A context boundary marks just the next model request. 1 denotes
// compaction and 2 denotes reset. A newer marker replaces an older one.
pub fn info_boundary(previous int, compaction bool, reset bool, request bool) int
	ensures
		result >= 0 && result <= 2
		!reset || result == 2
		reset || !compaction || result == 1
		reset || compaction || !request || result == 0
		reset || compaction || request || previous < 0 || previous > 2 || result == previous
{
	if reset { return 2 }
	if compaction { return 1 }
	if request || previous < 1 || previous > 2 { return 0 }
	return previous
}

// Never wrap a recorded duration into a plausible end time. Permit a
// tool to start before zero when an input clock is relative to the run.
pub fn info_time(at i64, duration i64, backward bool) bool
	ensures
		!result || (duration >= 0 && duration <= 9007199254740991)
		!result || (at >= -9007199254740991 && at <= 9007199254740991)
		!result || backward || at + duration <= 9007199254740991
		!result || !backward || at - duration >= -9007199254740991
		result || duration < 0 || duration > 9007199254740991 || at < -9007199254740991 || at > 9007199254740991 || (backward && at - duration < -9007199254740991) || (!backward && at + duration > 9007199254740991)
{
	if at < -9007199254740991 || at > 9007199254740991 || duration < 0 || duration > 9007199254740991 {
		return false
	}
	if backward { return at >= -9007199254740991 + duration }
	return at <= 9007199254740991 - duration
}
