module contracts

// Pi terminal store and worker call decisions. Durable starts survive a
// lost reply. A pending write has no safe automatic second dispatch.
pub fn window_authorized(own bool, live bool, permitted bool, machine bool, work bool,
	opening bool, located bool, now i64, expires i64, epoch i64) bool
	ensures
		result == (own && live && permitted && (!machine || work) && (!opening || (located && machine))
			&& now >= 0 && expires > now && epoch > 0)
		!result || own
		!result || !opening || (work && located)
{
	if !own || !live || !permitted || epoch <= 0 || now < 0 || expires <= now { return false }
	if opening && (!machine || !located) { return false }
	return !machine || work
}

pub fn window_release(granted bool, epoch i64, current i64, now i64, before i64, expires i64) bool
	ensures
		result == (granted && epoch > 0 && epoch == current && before >= 0 && now >= before && now < expires)
		!result || epoch == current
		!result || now >= before
{
	return granted && epoch > 0 && epoch == current && before >= 0 && now >= before && now < expires
}

// 0 refused, 1 first dispatch, 2 replay from the memo, 3 unresolved.
pub fn window_call(found bool, matches bool, done bool, writing bool, allowed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (allowed && !found)
		(result == 2) == (allowed && found && matches && (done || !writing))
		(result == 3) == (allowed && found && matches && writing && !done)
		!found || result != 1
{
	if !allowed { return 0 }
	if !found { return 1 }
	if !matches { return 0 }
	if writing && !done { return 3 }
	return 2
}

// Only an explicit pre-effect refusal permits forgetting the reservation.
// 0 hold, 1 forget, 2 finish. Conflicting reports are uncertain.
pub fn window_outcome(applied bool, refused bool, bound bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (bound && refused && !applied)
		(result == 2) == (bound && !refused && applied)
{
	if !bound || applied == refused { return 0 }
	if refused { return 1 }
	return 2
}

pub fn window_start(memo bool, saved i64, current i64) i64
	ensures
		result >= -1 && result <= 9007199254740991
		result < 0 || !memo || result == saved
		result < 0 || memo || result == current
		(result == -1) == (current < 0 || current > 9007199254740991
			|| (memo && (saved < 0 || saved > 9007199254740991)))
{
	if current < 0 || current > 9007199254740991 { return -1 }
	if !memo { return current }
	if saved < 0 || saved > 9007199254740991 { return -1 }
	return saved
}

pub fn window_cursor(current i64, next i64) i64
	ensures
		result >= -1 && result <= 9007199254740991
		(result == -1) == (current < 0 || next < 0 || current > 9007199254740991 || next > 9007199254740991)
		result < 0 || (result >= current && result >= next)
		result < 0 || result == next || result == current
{
	if current < 0 || current > 9007199254740991 || next < 0 || next > 9007199254740991 {
		return -1
	}
	if next > current { return next }
	return current
}

pub fn window_opened(now i64, latest i64) i64
	ensures
		result >= -1 && result <= 9007199254740991
		(result == -1) == (now < 0 || now > 9007199254740991 || latest < -1 || latest >= 9007199254740991)
		result < 0 || (result >= now && result > latest)
		result < 0 || result == now || result == latest + 1
{
	if now < 0 || now > 9007199254740991 || latest < -1 || latest >= 9007199254740991 { return -1 }
	if latest >= now { return latest + 1 }
	return now
}

pub fn window_capacity(running int, agent bool) bool
	ensures
		result == (running >= 0 && (!agent || running < 8))
{
	return running >= 0 && (!agent || running < 8)
}

pub fn window_expiry(now i64) i64
	ensures
		result >= 0
		now <= 86400000 || result == now - 86400000
		now > 86400000 || result == 0
{
	if now <= 86400000 { return 0 }
	return now - 86400000
}

pub fn window_unseen(shown bool, known bool, now i64, until i64, at i64, changed i64) bool
	ensures
		result == (!shown && known && now >= until && changed > at && at >= 0 && until >= 0)
{
	if shown || !known || at < 0 || until < 0 { return false }
	return now >= until && changed > at
}

pub fn window_wait(until_match bool, matched bool, closed bool, ended bool, quiet bool,
	settled bool, timed_out bool) int
	ensures
		result >= 0 && result <= 5
		(result == 1) == (until_match && matched)
		(result == 2) == (!(until_match && matched) && closed)
		(result == 3) == (!(until_match && matched) && !closed && ended)
		(result == 4) == (!closed && !ended && quiet && settled && !until_match && !timed_out)
		(result == 5) == (!(until_match && matched) && !closed && !ended && timed_out)
{
	if until_match && matched { return 1 }
	if closed { return 2 }
	if ended { return 3 }
	if timed_out { return 5 }
	if quiet && settled && !until_match { return 4 }
	return 0
}

// A late reply from a visit to A cannot navigate a newer visit to A.
// 0 ignore, 1 push an opened terminal, 2 replace with a restart,
// 3 replace with the default, 4 ask before closing a busy terminal.
pub fn window_navigation(bound bool, live bool, done bool, operation int, busy bool, selected bool) int
	ensures
		result >= 0 && result <= 4
		result == 0 || (bound && live && done)
		(result == 1) == (bound && live && done && operation == 1 && !busy)
		(result == 2) == (bound && live && done && operation == 2 && !busy)
		(result == 3) == (bound && live && done && operation == 3 && !busy && selected)
		(result == 4) == (bound && live && done && operation == 3 && busy)
{
	if !bound || !live || !done { return 0 }
	if operation == 3 {
		if busy { return 4 }
		if selected { return 3 }
	} else if !busy && (operation == 1 || operation == 2) {
		return operation
	}
	return 0
}

pub fn window_retry(closed bool, replaced bool, final_refusal bool, code int) bool
	ensures
		result == (!closed && !replaced && !final_refusal && code != 4000 && code != 4403 && code != 4404)
		!result || !closed
		!result || !final_refusal
{
	return !closed && !replaced && !final_refusal && code != 4000 && code != 4403 && code != 4404
}

// Clamp to zero before writing the preferred width. Actual layout also
// constrains the displayed width to half the available pane.
pub fn window_width(start int, origin int, current int) int
	ensures
		result >= -1 && result <= 3000000
		(result < 0) == (start < 0 || start > 1000000 || origin < -1000000 || origin > 1000000
			|| current < -1000000 || current > 1000000)
		result <= 0 || result == start + origin - current
		result != 0 || start + origin <= current
{
	if start < 0 || start > 1000000 || origin < -1000000 || origin > 1000000
		|| current < -1000000 || current > 1000000 {
		return -1
	}
	if start + origin <= current { return 0 }
	return start + origin - current
}

pub fn window_key(width int, direction int) int
	ensures
		result >= -1 && result <= 1000016
		(result < 0) == (width < 0 || width > 1000000 || (direction != -1 && direction != 1))
		result < 0 || direction != 1 || result == width + 16
		result < 0 || direction != -1 || width < 16 || result == width - 16
		result < 0 || direction != -1 || width >= 16 || result == 0
{
	if width < 0 || width > 1000000 { return -1 }
	if direction == 1 { return width + 16 }
	if direction != -1 { return -1 }
	if width < 16 { return 0 }
	return width - 16
}
