module contracts

// Identical generations let the transcript and Steps share a build.
// Revealing a note changes only detail one. A swapped card registry or
// a different session always forces reconstruction.
fn transcript_swap_view(detail int, note i64) bool
	requires
		detail >= 1
		detail <= 4
		note > 0
	ensures
		result
{
	standard := transcript_variant(detail, 0)
	focused := transcript_variant(detail, note)
	return standard == detail && (focused != standard) == (detail == 1)
		&& transcript_build_hit(standard, true, true, true, true, false)
		&& !transcript_build_hit(focused, true, true, true, false, true)
		&& !transcript_build_hit(standard, true, false, true, true, true)
		&& !transcript_build_hit(standard, true, true, false, true, true)
		&& transcript_build_hit(focused, true, true, true, true, false) == (detail != 1)
}

// A streamed answer can be committed while writing. Its identity stays
// stable and only the transition to settled triggers a second signal.
fn transcript_stream_then_commit(index int, count int, opened bool) bool
	requires
		index > 0
		index < count
	ensures
		result
{
	first := transcript_reveal(false, opened)
	return first != 0 && (first == 2) == opened
		&& transcript_arrived(0, index, count, true)
		&& !transcript_arrived(-1, index, count, true)
		&& !transcript_arrived(index, 0, count, true)
		&& transcript_reveal(first > 0, opened) == 0
		&& transcript_writing(false, true) == 1
		&& transcript_writing(true, true) == 0
		&& transcript_writing(true, false) == -1
		&& transcript_writing(false, false) == 0
}

// A passive scroll on an idle list never asks for a confirmation frame.
// After a swap, a queued draw from the retired owner cannot flush the
// new owner's work. A valid new ticket can still deliver it.
fn transcript_scroll_then_replacement(previous i64, delayed bool, moving bool) bool
	requires
		previous > 0
		previous < 9223372036854775807
	ensures
		result
{
	fresh := transcript_ticket(previous, 0, true)
	return transcript_gesture(0, 4, delayed, moving) == -1
		&& !transcript_frame(0, previous, false)
		&& !transcript_frame(fresh, previous, false)
		&& transcript_frame(fresh, fresh, false)
		&& transcript_gesture(0, 6, delayed, moving) == -1
}
