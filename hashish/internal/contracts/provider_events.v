module contracts

// Ordered private assistant events. Phase 0 awaits a start, 1 is live,
// 2 is complete and 3 is a provider error. -1 rejects the whole stream.
// Event codes are start, block, done and error in that order.
pub fn provider_phase(phase int, event int, allowed bool, next int, sequence int) int
	ensures
		result >= -1 && result <= 3 && result != 0
		result == -1 || (allowed && next == sequence && next >= 0 && next < 4096)
		(result == 1) == (allowed && next == sequence && next >= 0 && next < 4096 &&
			((phase == 0 && event == 1) || (phase == 1 && event == 2)))
		(result == 2) == (allowed && next == sequence && next >= 0 && next < 4096 && phase == 1 && event == 3)
		(result == 3) == (allowed && next == sequence && next >= 0 && next < 4096 &&
			(phase == 0 || phase == 1) && event == 4)
{
	if !allowed || next != sequence || next < 0 || next >= 4096 { return -1 }
	if phase == 0 && event == 1 { return 1 }
	if phase == 1 && event == 2 { return 1 }
	if phase == 1 && event == 3 { return 2 }
	if (phase == 0 || phase == 1) && event == 4 { return 3 }
	return -1
}

// Block indices are assigned in start order. Independent blocks may
// receive updates and end out of order. Redaction permits only an end.
pub fn provider_boundary(index int, count int, start bool, end bool, same bool,
	closed bool, redacted bool) bool
	ensures
		result == (count >= 0 && count <= 32 && index >= 0 &&
			((start && !end && index == count && count < 32) ||
			(!start && index < count && same && !closed && (!redacted || end))))
		!result || index < 32
{
	if index < 0 || count < 0 || count > 32 { return false }
	if start { return !end && index == count && count < 32 }
	return index < count && same && !closed && (!redacted || end)
}

// Authoritative end events replace the old value. Reserve against the
// completed size of the block and the aggregate across all blocks.
pub fn provider_bytes(total int, previous int, size int) int
	ensures
		result >= -1 && result <= 32768
		(result >= 0) == (total >= 0 && total <= 32768 && previous >= 0 &&
			previous <= total && size >= 0 && size <= 16384 && size <= 32768 - (total - previous))
		result < 0 || result == total - previous + size
{
	if total < 0 || total > 32768 || previous < 0 || previous > total || size < 0 || size > 16384 {
		return -1
	}
	if size > 32768 - (total - previous) { return -1 }
	return total - previous + size
}

pub fn provider_complete(bound bool, ended bool, matching bool, tools bool, tool_stop bool,
	allowed bool) bool
	ensures
		result == (allowed && bound && ended && matching && tools == tool_stop)
{
	return allowed && bound && ended && matching && tools == tool_stop
}

// Only the ordinary text of a successful, fully authorized stop may be
// returned as an answer. There is no automatic tool dispatch.
pub fn provider_answer(phase int, stopped bool, allowed bool, ordinary bool) bool
	ensures
		result == (phase == 2 && stopped && allowed && ordinary)
{
	return phase == 2 && stopped && allowed && ordinary
}
