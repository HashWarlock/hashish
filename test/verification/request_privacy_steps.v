module contracts

fn inbox_upgrade_then_rollback(previous int, incoming int, same bool, migrate bool) bool
	ensures
		!result
{
	first := form_registration(previous, incoming, same, migrate)
	back := form_registration(incoming, previous, true, true)
	return first == 2 && back != 0
}

fn inbox_incompatible_adapter(previous int, incoming int, saved int, matches bool, migration bool) bool
	ensures
		!result
{
	approval := form_registration(previous, incoming, matches, migration)
	read := form_read(saved, incoming, approval != 0, true)
	return approval == 0 && read != 0
}

fn inbox_custom_after_upgrade(eligible bool, replied bool, now i64, due i64, allowed bool) bool
	ensures
		!result
{
	can_read := form_rule(false, true, false, false, true, false)
	return inbox_action(eligible, replied, false, now, due, allowed, can_read)
}

fn inbox_sealed_on_upgrade(now i64, due i64, authorized bool, readable bool) bool
	ensures
		!result
{
	open := inbox_action(true, false, false, now, due, authorized, readable)
	return open && (inbox_tally(2, false, true, false, false) || inbox_tally(3, false, true, true, false))
}

fn inbox_closed_observer(policy int, replied bool, transcript bool) bool
	ensures
		!result
{
	tally := inbox_tally(policy, false, false, replied, true)
	link := inbox_link(true, transcript, true, false)
	return tally || link
}
