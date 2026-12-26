module contracts

// Only an explicit per-turn request for fixed catalog reads can retain
// private results. Discovery can change the set of tools between calls.
pub fn retain_reads(consent bool, selected bool, reads bool, dynamic bool, dependent bool) bool
	ensures
		result == (consent && selected && reads && !dynamic && !dependent)
		!result || (consent && reads && !dynamic)
{
	return consent && selected && reads && !dynamic && !dependent
}

// The last intent may still be pending when a process loses its lease.
// Neither an empty nor an incomplete prefix can enter overflow review.
pub fn retained_prefix(limit int, prior int, intent bool, done bool, outputs int, review bool) bool
	ensures
		result == (limit >= 1 && limit <= 4 && prior >= 0 && prior < limit
			&& (intent || (prior == 0 && !done)) && (!review || done)
			&& ((done && outputs == prior + 1) || (!done && outputs == prior)))
		!result || (outputs >= 0 && outputs <= limit)
		!result || !review || (intent && done && outputs >= 1 && outputs <= 4)
{
	if !read_budget(4, limit) || prior < 0 || prior >= limit { return false }
	if !intent && (prior != 0 || done) { return false }
	if done { return outputs == prior + 1 }
	return !review && outputs == prior
}

// Accept only the ordered, bounded events between the first claim and a
// typed rejection. A replacement lease does not consume a tool slot.
pub fn retained_event(position int, pairs int, action string) int
	ensures
		result == -1 || (pairs >= 1 && pairs <= 4 && position >= 0 && position <= 2 * pairs
			&& result >= position && result <= 2 * pairs)
		(result >= 0) == (pairs >= 1 && pairs <= 4 && position >= 0 && position <= 2 * pairs
			&& (action == 'claim' || (position < 2 * pairs &&
			((position % 2 == 0 && action == 'tool_intent') || (position % 2 == 1 && action == 'tool_result')))))
		result == -1 || ((result == position) == (action == 'claim'))
		result == -1 || action == 'claim' || result == position + 1
{
	if pairs < 1 || pairs > 4 || position < 0 || position > pairs * 2 { return -1 }
	if action == 'claim' { return position }
	if position == pairs * 2 { return -1 }
	if position % 2 == 0 && action == 'tool_intent' { return position + 1 }
	if position % 2 == 1 && action == 'tool_result' { return position + 1 }
	return -1
}

// 0 refuses, 1 projects a recorded pair and 2 executes the pending read.
// A missing output for a committed call can never fall back to execution.
pub fn retained_action(authorized bool, committed bool, calls int, results int, index int) int
	ensures
		result >= 0 && result <= 2
		committed || result != 1
		!committed || result != 2
		(result == 1) == (authorized && committed && calls >= 1 && calls <= 4 && results >= 0
			&& results <= calls && calls - results <= 1 && index >= 0 && index < results)
		(result == 2) == (authorized && !committed && calls >= 1 && calls <= 4
			&& results == calls - 1 && index == results)
{
	if !authorized || calls < 1 || calls > 4 || results < 0 || results > calls
		|| calls - results > 1 || index < 0 { return 0 }
	if committed { return if index < results { 1 } else { 0 } }
	if results < calls && index == results { return 2 }
	return 0
}
