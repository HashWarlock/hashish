module contracts

// Reject invalid clocks before mutating the loop. Reserve room for the
// longest heartbeat interval, including the single wake grace period.
pub fn connection_clock(previous i64, now i64) bool
	ensures
		result == (previous >= 0 && now >= previous && now <= 9223372036854749807)
		!result || (now + 20000 > now && now + 26000 <= 9223372036854775807)
{
	return previous >= 0 && now >= previous && now <= max_i64 - 26000
}

// A link, timeout or retry answer belongs only to its live registration.
// Zero represents an empty slot and can never authorize a callback.
pub fn connection_callback(active u64, received u64) bool
	ensures
		result == (active != 0 && received == active)
{
	return received != 0 && received == active
}

// 0 leaves the timer armed, 1 opens the waiting connection, 2 closes
// a timed-out or stale link, 3 consumes the timer without a reconnect.
pub fn connection_timer(active u64, received u64, now i64, due i64, last i64,
	waiting bool, connecting bool) int
	ensures
		result >= 0 && result <= 3
		(result != 0) == (active != 0 && received == active && due >= 0 && due <= now
			&& last >= 0 && last <= now && !(waiting && connecting))
		(result == 1) == (result != 0 && waiting)
		(result == 2) == (result != 0 && !waiting && (connecting || now - last > 25000))
		(result == 3) == (result != 0 && !waiting && !connecting && now - last <= 25000)
{
	if !connection_callback(active, received) || due < 0 || now < due || last < 0
		|| last > now || (waiting && connecting) { return 0 }
	if waiting { return 1 }
	if connecting || now - last > 25000 { return 2 }
	return 3
}

// Never close on the exact stale boundary. A recent frame can extend
// the one-second wake grace, including when both deadlines coincide.
pub fn connection_wake(now i64, last i64) i64
	requires
		last >= 0 && last <= now && now <= 9223372036854749807
	ensures
		result >= now + 1000 && result > last + 25000
		result == now + 1000 || result == last + 25001
		result <= 9223372036854775807
{
	grace := now + 1000
	stale := last + 25001
	if grace > stale { return grace }
	return stale
}

// The delay applies to this disconnect. The following backoff advances
// once even for offline and wake retries. A stable link resets it first.
pub fn connection_retry(now i64, opened i64, woken i64, offline bool, backoff int) (due i64, next int)
	requires
		now >= 0 && now <= 9223372036854749807
		opened >= -1 && opened <= now && woken >= -1 && woken <= now
		backoff >= 250 && backoff <= 5000
	ensures
		due >= now && due <= now + 5000 && next >= 250 && next <= 5000
		(due == now) == (woken >= 0 && now - woken <= 26000)
		due == now || !offline || due == now + 5000
		due == now || offline || (opened >= 0 && now - opened >= 10000 && due == now + 250)
			|| ((opened < 0 || now - opened < 10000) && due == now + backoff)
		(opened >= 0 && now - opened >= 10000 && next == 500)
			|| ((opened < 0 || now - opened < 10000)
				&& ((backoff <= 2500 && next == backoff * 2) || (backoff > 2500 && next == 5000)))
{
	mut delay := backoff
	if opened >= 0 && now - opened >= 10000 { delay = 250 }
	mut following := delay * 2
	if following > 5000 { following = 5000 }
	if woken >= 0 && now - woken <= 26000 { return now, following }
	if offline { return now + 5000, following }
	return now + delay, following
}
