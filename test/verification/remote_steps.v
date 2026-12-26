module contracts

// A successful admission cannot authorize a later delivery by itself.
// This models a grant change during a read, even after an ack was parsed.
fn remote_revoked_steps(origin bool, user bool, product bool, live bool,
	allowed bool, revoked bool, cursor int, offered int) (forward bool, deliver bool)
	ensures
		forward == (origin && user && product && live && allowed)
		!deliver || (forward && !revoked && offered > 0 && offered >= cursor)
		!revoked || !deliver
{
	before := remote_route(origin, user, product, allowed, live)
	if !before { return false, false }
	step, _ := link_command('a', 1, true, true, false, cursor, offered)
	after := remote_route(origin, user, product, allowed && !revoked, live)
	return true, step == 2 && after
}

// Old and duplicate turns cannot acknowledge a second page, even if its
// cursor and hold match. At exhaustion there is no next turn.
fn remote_replay_steps(turn int, frames int) (first int, duplicate int, subsequent int)
	requires
		turn > 0 && turn < 2147483647 && frames >= 0 && frames <= 16
	ensures
		first == turn + 1
		duplicate == 0
		(turn == 2147483646 && subsequent == 0) || (turn < 2147483646 && subsequent == turn + 2)
{
	next := remote_turn(turn, turn, true, frames)
	stale := remote_turn(next, turn, true, frames)
	return next, stale, remote_turn(next, next, true, 0)
}

// One active upstream read, two waiters. Cancelling both before the
// reply frees its slot must not start either one.
fn remote_queue_steps(id i64, remove_first bool, remove_last bool) (initial int, pending int, started int)
	requires
		id >= 0 && id <= 9007199254740989
	ensures
		initial == 2
		pending == 1
		started >= 0 && started <= 1
		(started == 0) == (remove_first && remove_last)
{
	n := remote_window(true, 1)
	first := remote_submit(n, 0, 0, false, id, 1)
	second := remote_submit(n, 1, 0, false, id + 1, 1)
	third := remote_submit(n, 1, 1, false, id + 2, 1)
	if second != 1 || third != 1 { return first, 0, -1 }
	mut left := 2
	if remove_first { left-- }
	if remove_last { left-- }
	return first, third, remote_drain(n, 0, left)
}

// A reused call ID cannot consume a slot, even after its predecessor
// settled. Only a strictly newer ID can be accepted by this binding.
fn remote_number_steps(prior i64, next i64, live bool, used int) (sent bool, repeat bool)
	requires
		prior >= -1 && next > prior && next <= 9007199254740991
		used >= 0 && used < 8
	ensures
		sent == live
		!repeat
{
	ok := remote_method(live, 4, 1, 0, prior, next, used)
	return ok, remote_method(live, 4, 1, 0, next, next, 0)
}

// A result already on its pipe may arrive after abort. It can never
// replenish a second credit or pass to a new owner on a released link.
fn remote_cancel_steps(cancelled bool, revoked bool, revision i64, offered int) (deliver bool, again int)
	requires
		offered > 0 && revision >= offered && revision <= 2147483647
	ensures
		deliver == (!cancelled && !revoked)
		again == 0
{
	action := remote_reply(true, !cancelled, revision, offered)
	allowed := remote_route(true, true, true, !revoked, true)
	return action == 2 && allowed, remote_reply(false, true, revision, offered)
}
