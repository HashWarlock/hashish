module contracts

// The real response gate, independent usage checks, and model history
// projection must agree on both kinds of successful terminal reply.
pub fn completion_history(reason string, size int, output int, valid bool, original int,
	input int, window int, reset int, revision int) (empty bool, short bool, overflow bool)
	requires
		reset >= 0 && revision > reset
		original == 0 || (original > 0 && original <= 10000000)
		input >= 0 && input <= 10000000
		window >= 0 && window <= 10000000
	ensures
		!empty || (reason == 'length' && size == 0 && output == 0)
		reason != 'length' || size != 0 || output != 0 || empty
		!empty || original == 0 || short
		!short || (reason == 'length' && output >= 0 && output < original)
		!short || !overflow || output == 0
		!overflow || (window > 0 && input * 100 >= window * 99)
{
	if !completion_text(reason, size, output, valid) { return false, false, false }
	return completion_receipt('respond', 'assistant', 'completed', size != 0, reason,
		output == 0, false, reset, revision),
		completion_short(reason, output, original),
		completion_overflow(reason, input, output, window)
}

// A reopened chain cannot cycle, cross the reset, or advance beyond the
// requested snapshot, even when an otherwise valid link is spliced in.
pub fn replay_receipts(older int, newer int, current int, reset int, head int) bool
	ensures
		!result || (current <= head && current > newer && newer > reset && reset >= 0)
		!result || older == 0 || (older > reset && older < newer && older < current)
		!result || current != older
{
	return completion_link(newer, current, reset, head) && completion_link(older, newer, reset, current)
}

// Apply the same gates to two consecutive provider rejections. Only an
// approved, completed and placed summary can reach the second request.
pub fn one_overflow(allowed bool, consent bool, eligible bool, advances bool, same_plan bool,
	completed bool, placed bool) (resume bool, repeat bool)
	ensures
		resume == (allowed && consent && eligible && advances && same_plan && completed && placed)
		!repeat
{
	first := overflow_recovery(true, false, allowed, advances, true)
	approved := overflow_preapproved(allowed, consent, eligible, true, first == 1, false, same_plan)
	if !approved || !overflow_resume(completed, placed) { return false, false }
	second := overflow_recovery(true, true, allowed, advances, true)
	return true, overflow_preapproved(allowed, consent, eligible, true, second == 1, true, same_plan)
}

// A clock change after activation cannot manufacture the first claim.
// A held generation has a release deadline, never a timer-only route.
pub fn timed_overflow(owner bool, held bool, released bool, start i64, now i64, consent bool,
	same_plan bool, resumed bool) bool
	requires
		start >= 1 && start <= 8640000000000000
		now >= 0 && now <= 8640000000000000
	ensures
		result == (owner && !held && !released && now >= start && consent && same_plan && !resumed)
		!result || (now >= start && !held && !resumed)
{
	if generation_wake(owner, held, released, now >= start) != 1 { return false }
	if !overflow_timer(held, 'time', start, now) { return false }
	return overflow_preapproved(true, consent, true, true, true, resumed, same_plan)
}

// The summary advances the conversation but cannot authorize the current
// file version. Check both sides of the permission boundary independently.
pub fn resumed_attachment(original int, summary int, slot int, selected int, duplicate bool,
	matches bool, read bool, context bool, generate bool, had_files bool, unchanged bool) bool
	ensures
		result == (original > 0 && summary > original && selected == original
			&& slot >= 0 && slot < 4 && !duplicate && matches && read && context && generate
			&& had_files && unchanged)
		!result || selected < summary
{
	if !attachment_access(read, context, generate, true) { return false }
	prior := attachment_origin(original, false, 0, false, 0)
	later := attachment_origin(summary, false, 0, true, original)
	return attachment_resume(original, later, had_files, true, unchanged)
		&& attachment_slot(slot, selected, prior, duplicate, matches)
		&& attachment_slot(slot, selected, later, duplicate, matches)
}
