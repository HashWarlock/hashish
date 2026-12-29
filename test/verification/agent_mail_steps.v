module contracts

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
