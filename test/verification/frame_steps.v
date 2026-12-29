module contracts

fn frame_hold_step(armed bool, match_text bool, next_hit bool) int
	ensures
		!armed || !match_text || result == 2
		armed || result == 1
{
	first := frame_submit(true, true, 0, armed, match_text)
	held := if first == 2 { 1 } else { 0 }
	return frame_submit(true, true, held, armed, next_hit)
}

fn frame_partial_step(count int, hit bool) int
	ensures
		(result == 1) == (count >= 2)
		result != 0
{
	want := frame_release(true, 2, count, false)
	left := frame_remaining(2, want, want)
	return frame_submit(true, true, left, left > 0, hit)
}

fn frame_retry_step(sent int, hit bool) int
	requires
		sent >= 0 && sent < 3
	ensures
		result == 2
{
	request := frame_release(true, 3, 0, true)
	left := frame_remaining(3, request, sent)
	return frame_submit(true, true, left, false, hit)
}

fn frame_zero_step(queued int, count int) int
	requires
		queued >= 0 && count <= 0
	ensures
		result == queued
{
	request := frame_release(true, queued, count, false)
	return frame_remaining(queued, request, request)
}

fn frame_busy_step(queued int, count int, hit bool) bool
	ensures
		!result
{
	return frame_release(false, queued, count, false) >= 0
		|| frame_submit(false, true, queued, true, hit) != 0
}

fn frame_observe_step(valid bool, plain bool) bool
	ensures
		result == (valid && plain)
{
	return frame_observation(1, valid, plain) == 1
}
