module contracts

fn mail_stale_watch(present bool, healthy bool, found bool, same bool,
	live bool, send bool, answer bool, stop bool) bool
	ensures
		result
{
	transition := mail_follow(present, healthy, found, same)
	shown := mail_show(transition == 1, live, send, answer, stop)
	return !shown || (present && healthy && found && same && live)
}

// A session may be a candidate in all three passes. Every item
// answers at most once, and a reply can never be a read or stop.
fn mail_discovery(own bool, live bool, present bool, same bool, open bool, admin bool,
	send bool, grant bool) bool
	ensures
		result
{
	start := mail_decision(false, own, live, present, same, open, admin, false)
	reply := mail_decision(send, own, live, present, same, open, admin, grant)
	a := mail_listing(1, start, same, open, admin, send)
	b := mail_listing(2, start, same, open, admin, send)
	c := mail_listing(3, reply, same, open, admin, send)
	return (a == 0 || b == 0) && ((a > 0 || b > 0) == (start == 1))
		&& (c == 0 || (a == 0 && b == 0 && start > 2 && send && grant && !own && live))
}

fn mail_settings_revoked(person bool, rank int, live bool, active bool) bool
	ensures
		result
{
	party := if person { 1 } else { 2 }
	before := mail_settings(true, true, party, 4)
	after := mail_settings(active, live, party, rank)
	return before == 2 && ((before == after) == (active && live &&
		(rank == 4 || (person && rank == 3))))
}

fn mail_page_total(first int, second int, third int) bool
	ensures
		result
{
	one := mail_page_left(50, first)
	two := mail_page_left(one, second)
	three := mail_page_left(two, third)
	return three < 0 || (first >= 0 && second >= 0 && third >= 0 && first + second + third <= 50)
}

fn mail_reply_after_loss(placed bool, refused bool, removed bool) bool
	ensures
		result == (!placed && refused && !removed)
{
	first := mail_decision(true, false, true, true, false, false, false, true)
	debit := mail_reserve(true, false, false, first, true)
	outcome := mail_receipt(debit == 3, true, placed, refused, removed)
	returned := outcome == 2
	second := mail_decision(true, false, !removed, true, false, false, false, returned)
	return mail_reserve(!removed, false, false, second, returned) == 3
}

fn mail_repeat(placed bool, send bool, grant bool, changed bool, approved bool) bool
	ensures
		result
{
	state := mail_receipt(true, true, placed, false, false)
	fresh := mail_decision(send, false, true, true, true, true, true, grant)
	replayed := mail_reserve(approved, state == 1 || state == 4, !changed, fresh, grant)
	return replayed < 2 && (replayed == 1) == (approved && !changed)
}

fn mail_private_toggle(had bool, open bool) bool
	ensures
		result
{
	hidden := mail_open(had, false, open, true)
	restored := mail_open(had, false, open, false)
	return !hidden && restored == (!had || open)
}
