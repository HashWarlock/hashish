module main

// Browser lifecycle files share one room revision. Hold only file handles
// until the writer confirms a path. Bound both the picker and a single drop.
pub fn panel_accept(writer bool, queued int, picked int) bool
	ensures
		result == (writer && queued >= 0 && queued < 16 && picked > 0 && picked <= 16 - queued)
		!result || (writer && picked <= 16 && queued <= 16 - picked)
{
	return writer && queued >= 0 && queued < 16 && picked > 0 && picked <= 16 - queued
}

// 0 unavailable, 1 create, 2 ask to replace, 3 wait for an earlier name,
// 4 protect a draft, 5 invalid path, 6 invalid size, 7 no free slot.
pub fn panel_choice(writer bool, path bool, size int, count int, exists bool,
	earlier bool, draft bool) int
	ensures
		result >= 0 && result <= 7
		(result == 0) == (!writer || count < 0 || count > 64)
		(result == 1) == (writer && path && size > 0 && size <= 4096 && count >= 0 && count < 64 && !exists && !earlier && !draft)
		(result == 2) == (writer && path && size > 0 && size <= 4096 && count > 0 && count <= 64 && exists && !earlier && !draft)
		result != 3 || earlier
		result != 4 || draft
		result != 7 || count == 64 || (exists && count == 0)
{
	if !writer || count < 0 || count > 64 { return 0 }
	if !path { return 5 }
	if size <= 0 || size > 4096 { return 6 }
	if earlier { return 3 }
	if draft { return 4 }
	if exists && count > 0 { return 2 }
	if exists || count == 64 { return 7 }
	return 1
}

// The host supplies strict UTF-8 decoding and JSON parsing. Reject truncated
// reads and text containing a private link before it leaves this device.
// 0 valid, 1 bad bytes, 2 blank, 3 private, 4 invalid JSON.
pub fn panel_content(expected int, read int, decoded bool, text bool,
	private_link bool, json_ok bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (expected > 0 && expected <= 4096 && read == expected && decoded && text && !private_link && json_ok)
		result != 3 || private_link
{
	if expected <= 0 || expected > 4096 || expected != read || !decoded { return 1 }
	if !text { return 2 }
	if private_link { return 3 }
	if !json_ok { return 4 }
	return 0
}

// Recheck after every asynchronous read. A choice refers to the exact
// revision shown to the user, including the distinction between add/replace.
pub fn panel_commit(shown int, current int, same bool, active bool, idle bool, content int) bool
	ensures
		result == (same && active && idle && content == 0 && shown == current && (current == 1 || current == 2))
		!result || (current != 2 || shown == 2)
{
	return same && active && idle && content == 0 && shown == current && (current == 1 || current == 2)
}

// Match the non-inherited event for this actor, request, path and next
// revision AND the current manifest bytes. Retry the same request only on
// the original snapshot. A changed room always needs a new decision.
// 0 review, 1 confirmed, 2 retry.
pub fn panel_receipt(same bool, advanced bool, event bool, version bool, bytes bool) int
	ensures
		(result == 1) == (!same && advanced && event && version && bytes)
		(result == 2) == (same && !advanced && !event && !version)
		result >= 0 && result <= 2
{
	if !same && advanced && event && version && bytes { return 1 }
	if same && !advanced && !event && !version { return 2 }
	return 0
}
