module contracts

fn reader_drag_then_confirm() bool
	ensures
		result
{
	held := transcript_gesture(0, 1, false, false)
	dragged := transcript_gesture(held, 4, false, false)
	wait := transcript_gesture(dragged, 2, false, false)
	first := transcript_gesture(wait, 6, false, false)
	second := transcript_gesture(first, 6, false, false)
	return wait == 3 && first == 4 && second == 5
		&& transcript_gesture(second, 6, false, false) == 0
}

fn reader_tap_then_late_frame() bool
	ensures
		result
{
	held := transcript_gesture(0, 1, false, false)
	lifted := transcript_gesture(held, 2, false, false)
	return lifted == 0 && transcript_gesture(lifted, 6, false, false) == -1
}

fn reader_stalled_confirmation(frame int, moving bool, delayed bool) bool
	requires
		frame >= 3
		frame <= 5
	ensures
		result == (moving || delayed)
{
	return transcript_gesture(frame, 6, delayed, moving) == 3
}

fn reader_commit_supersedes_frame(pending i64, offered i64, before bool, after bool) bool
	ensures
		!result
{
	return transcript_frame(pending, offered, false)
		&& transcript_preview(true, true, true, true, true, before, after)
}

fn reader_watch_never_adds_blocks(product bool, room bool, entries bool) bool
	ensures
		!result
{
	return transcript_projection(true, false, product, room, entries)
}

fn reader_no_document_reformat(bytes int, left int, count int) bool
	ensures
		!result
{
	return transcript_candidate(true, true, true, bytes, left)
		&& transcript_blocks(true, count, 2048)
}
