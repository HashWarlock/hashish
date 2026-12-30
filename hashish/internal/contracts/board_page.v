module contracts

// Pi canvas/board-view.tsx, toolbar.tsx and gestures.ts. A page
// capability is checked again for each request and before projection.
// 1 view, 2 camera/presence, 3 style, 4 gesture/text, 5 undo, 6 redo,
// 7 request Clear, 8 commit Clear, 9 dismiss.
pub fn board_page_gate(op int, live bool, read bool, draw bool, wipe bool, epoch i64, current i64) bool
	ensures
		!result || (live && read && epoch > 0 && epoch == current && op >= 1 && op <= 9)
		!result || op < 3 || op > 6 || draw
		!result || (op != 7 && op != 8) || wipe
		result == (live && read && epoch > 0 && epoch == current && op >= 1 && op <= 9 && (op <= 2 || op == 9 || (op <= 6 && draw) || (op >= 7 && wipe)))
{
	if !live || !read || epoch <= 0 || epoch != current || op < 1 || op > 9 { return false }
	if op <= 2 || op == 9 { return true }
	if op <= 6 { return draw }
	return wipe
}

// Bind an explicit confirmation to one pending request, one view and
// the exact revision that the person reviewed. Consume before writing.
pub fn board_page_clear(allowed bool, pending bool, matches bool, reviewed i64, revision i64) bool
	ensures
		result == (allowed && pending && matches && reviewed >= 0 && reviewed == revision)
{
	return allowed && pending && matches && reviewed >= 0 && reviewed == revision
}

// A release must match the most recent issued page token. Replayed
// or out-of-order updates never re-apply a gesture.
pub fn board_page_ticket(current i64, offered i64, bound bool) i64
	ensures
		(result > 0) == (bound && current > 0 && current < 9007199254740991 && current == offered)
		result == -1 || (result > 0 && result == current + 1 && result > offered && result <= 9007199254740991)
{
	if !bound || current <= 0 || current >= 9007199254740991 || current != offered { return -1 }
	return current + 1
}

// 0 cancel, 1 pan, 2 pen, 3 text, 4 eraser, 5 pinch.
pub fn board_page_press(tool int, draw bool, pan bool, fingers int, cancelled bool) int
	ensures
		result >= 0 && result <= 5
		(result == 0) == (cancelled || fingers < 1 || fingers > 2 || tool < 1 || tool > 3)
		result < 2 || result == 5 || (draw && !pan && fingers == 1 && result == tool + 1)
		result != 1 || fingers == 1 && (pan || !draw)
		result != 5 || fingers == 2
{
	if cancelled || fingers < 1 || fingers > 2 || tool < 1 || tool > 3 { return 0 }
	if fingers == 2 { return 5 }
	if pan || !draw { return 1 }
	return tool + 1
}

// 0 ignore, 1 start a new label, 2 share the top text editor.
pub fn board_page_text(draw bool, text_hit bool, live bool) int
	ensures
		(result == 0) == (!draw || !live)
		(result == 1) == (draw && live && !text_hit)
		(result == 2) == (draw && live && text_hit)
{
	if !draw || !live { return 0 }
	if text_hit { return 2 }
	return 1
}

// Each consecutive stroke shares the last sample with its predecessor.
// Cap a single client gesture to bound conversion work. A tap draws a dot.
pub fn board_page_segment(left int) int
	ensures
		(result == 0) == (left < 1 || left > 16384)
		result == 0 || (result >= 1 && result <= 2000 && result <= left)
		result == 0 || result == left || result == 2000
		result == 0 || left <= 2000 || left - result + 1 < left
{
	if left < 1 || left > 16384 { return 0 }
	if left > 2000 { return 2000 }
	return left
}

// The stored camera wins. Fitting happens only on the first measurable
// frame and never in response to later edits.
pub fn board_page_fit(stored bool, decided bool, width int, height int, rows int) bool
	ensures
		result == (!stored && !decided && width > 0 && height > 0 && rows >= 1 && rows <= 5000)
{
	return !stored && !decided && width > 0 && height > 0 && rows >= 1 && rows <= 5000
}

pub fn board_page_follow(selected bool, visible bool, own_gesture bool, same_actor bool) bool
	ensures
		result == (selected && visible && !own_gesture && !same_actor)
{
	return selected && visible && !own_gesture && !same_actor
}

// Discard missing editor targets and reject edits outside the original
// text lineage, even after restoration under the same ID.
pub fn board_page_editor(draw bool, exists bool, same_lineage bool, active bool) bool
	ensures
		result == (draw && exists && same_lineage && active)
{
	return draw && exists && same_lineage && active
}
