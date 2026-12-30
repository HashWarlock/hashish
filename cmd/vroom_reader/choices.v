module main

// Only the running generation can own the live row. A commit may arrive
// before a task update, including an answer with no visible text.
pub fn transcript_preview(current bool, generating bool, running bool, committed bool,
	has_text bool, before bool, after bool) bool
// verify 	ensures
// verify 		result == (current && generating && running && !committed && (has_text || before || after))
{
	return current && generating && running && !committed && (has_text || before || after)
}

// Pi transcript/list/gesture.ts (MIT, docs/vroom/PI-LICENSE).
// State 0 is idle, 1 held, 2 dragged, 3 waiting for quiet, 4 and 5
// awaiting confirmation frames. Return -1 to leave the clock alone.
// Events 1 press, 2 release, 3 wheel/key, 4 scroll, 5 rested, 6 clock.
pub fn transcript_gesture(state int, event int, delayed bool, moving bool) int
// verify 	ensures
// verify 		result >= -1 && result <= 5
// verify 		(state >= 0 && state <= 5) || result == -1
// verify 		(result == 1) == (event == 1 && state >= 0 && state <= 5)
// verify 		(result == 2) == (event == 4 && (state == 1 || state == 2))
// verify 		(result == 0) == ((state == 1 && event == 2)
// verify 			|| (state >= 3 && state <= 5 && event == 5)
// verify 			|| (state == 5 && event == 6 && !delayed && !moving))
// verify 		(result == 4) == (state == 3 && event == 6 && !delayed && !moving)
// verify 		(result == 5) == (state == 4 && event == 6 && !delayed && !moving)
// verify 		(result == 3) == ((state == 2 && event == 2)
// verify 			|| (event == 3 && (state == 0 || (state >= 3 && state <= 5)))
// verify 			|| (state >= 3 && state <= 5 && (event == 4 || (event == 6 && (delayed || moving)))))
{
	if state < 0 || state > 5 { return -1 }
	if event == 1 { return 1 }
	if state == 1 || state == 2 {
		if event == 4 { return 2 }
		if event != 2 { return -1 }
		if state == 2 { return 3 }
		return 0
	}
	if event == 3 { return 3 }
	if state < 3 { return -1 }
	if event == 4 { return 3 }
	if event == 5 { return 0 }
	if event != 6 { return -1 }
	if delayed || moving { return 3 }
	if state == 3 { return 4 }
	if state == 4 { return 5 }
	return 0
}

pub fn transcript_delay(quiet bool) int
// verify 	ensures
// verify 		quiet || result == 50
// verify 		!quiet || result == 150
{
	if quiet { return 150 }
	return 50
}
