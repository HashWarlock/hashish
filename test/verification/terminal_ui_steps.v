module contracts

fn card_no_side(open bool, details bool, subject bool) bool
	ensures
		result
{
	return card_source(open, false, details, subject) == 0
}

fn card_nested(failed bool, errors bool) bool
	ensures
		result
{
	return card_body(true, false, failed, errors, true) == 3 &&
		card_body(false, true, failed, errors, true) == 1
}

fn side_watch(epoch i64) bool
	ensures
		result
{
	return side_offers(true, true, true, false, epoch) == 1
		&& side_offers(true, true, false, true, epoch) == 1
}

fn side_new_visit(held bool, located bool, usable bool, epoch i64) bool
	ensures
		result
{
	return side_offers(false, held, located, usable, epoch) == 0
}

fn side_old_reply(before i64, after i64) bool
	ensures
		result
{
	if before == after { return true }
	return !side_accept(true, true, true, before, after)
}

fn kept_no_link(live bool, named bool) bool
	ensures
		result
{
	return kept_session(false, live, named) == 0
		&& kept_session(true, false, named) != 1 && kept_session(true, live, false) != 1
}

fn kept_revoked(epoch i64, start i64) bool
	ensures
		result
{
	return !kept_confirm(false, true, true, epoch, epoch, start, start)
		&& !kept_confirm(true, true, false, epoch, epoch, start, start)
		&& !kept_confirm(true, false, true, epoch, epoch, start, start)
}

fn kept_replaced(epoch i64, latest i64, start i64, seen i64) bool
	ensures
		result
{
	if epoch == latest && start == seen { return true }
	return !kept_confirm(true, true, true, epoch, latest, start, seen)
}
