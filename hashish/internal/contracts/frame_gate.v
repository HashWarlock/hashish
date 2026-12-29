module contracts

// A recorded send either refuses admission (0), forwards (1) or queues
// (2). Once one send is withheld, matching no longer matters.
pub fn frame_submit(idle bool, room bool, queued int, armed bool, hit bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!idle || !room || queued < 0)
		(result == 1) == (idle && room && queued == 0 && (!armed || !hit))
		(result == 2) == (idle && room && (queued > 0 || (queued == 0 && armed && hit)))
		queued <= 0 || result != 1
{
	if !idle || !room || queued < 0 { return 0 }
	if queued > 0 || (armed && hit) { return 2 }
	return 1
}

// Like splice(0, count). Omission releases all. An explicit negative
// count releases nothing. A busy sink cannot recursively drain the queue.
pub fn frame_release(idle bool, queued int, count int, all bool) int
	ensures
		result >= -1
		(result == -1) == (!idle || queued < 0)
		result < 0 || (result >= 0 && result <= queued)
		!idle || queued < 0 || (!all && count < queued) || result == queued
		!idle || queued < 0 || all || count >= 0 || result == 0
		!idle || queued < 0 || all || count < 0 || count > queued || result == count
{
	if !idle || queued < 0 { return -1 }
	if all || count >= queued { return queued }
	if count < 0 { return 0 }
	return count
}

// Only the accepted prefix leaves the queue. Keep the failed frame at
// the front. A release with no held messages still disarms the gate.
pub fn frame_remaining(queued int, requested int, sent int) int
	ensures
		result >= -1
		(result == -1) == (sent < 0 || requested < sent || queued < requested)
		result < 0 || (result == queued - sent && result <= queued)
		result != 0 || (queued == sent && requested == sent)
		result < 0 || sent >= requested || result > 0
{
	if sent < 0 || requested < sent || queued < requested { return -1 }
	return queued - sent
}

// IDs alone suffice for releases, calls and follows. To report a hold
// the test observer needs complete, uncompressed fields.
pub fn frame_observation(kind int, valid bool, plain bool) int
	ensures
		(result == 1) == (valid && kind == 1 && plain)
		(result == 2) == (valid && kind == 2)
		(result == 3) == (valid && kind == 3)
		(result == 19) == (valid && kind == 19)
		result == 0 || result == 1 || result == 2 || result == 3 || result == 19
{
	if !valid { return 0 }
	if kind == 1 && plain { return 1 }
	if kind == 2 || kind == 3 || kind == 19 { return kind }
	return 0
}
