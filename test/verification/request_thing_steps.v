module contracts

fn make_no_interface_input(valid bool) bool
	ensures
		!result
{
	category := make_request_category(false, true)
	return make_request_suggestion(category, true, true, valid)
}

fn make_still_concrete(iface bool, now_registered bool, implements_target bool) bool
	ensures
		!result
{
	category := make_request_category(true, iface)
	return make_request_match(category, true, false, now_registered, implements_target)
}

fn make_lost_interface(exact bool) bool
	ensures
		!result
{
	category := make_request_category(false, true)
	return make_request_match(category, true, exact, false, true)
}

fn make_late_recipient(allowed bool) bool
	ensures
		!result
{
	return make_request_write(false, true, true, 10, 11, true, true, allowed, true, false)
}

fn make_downgrade(sibling bool) int
	ensures
		result == 1
{
	ok := make_request_write(true, sibling, true, 10, 11, true, true, false, true, false)
	return make_request_finish(true, ok)
}

fn make_reload_while_preparing(allowed bool) int
	ensures
		result == 1
{
	ok := make_request_write(true, true, true, 10, 11, true, true, allowed, false, false)
	return make_request_finish(true, ok)
}

fn make_deadline_closed(deadline i64, grant bool) bool
	ensures
		!result
{
	return make_request_write(true, true, true, deadline, deadline, grant, true, true, true, false)
}

fn make_competing_writers(first_won bool) int
	ensures
		(result == 1) == first_won
		(result == 2) == !first_won
{
	next := make_request_write(true, true, !first_won, 10, 11, true, true, true, true, false)
	return make_request_finish(true, next)
}

fn make_failed_commit(authorized bool) int
	ensures
		result == 1
{
	ok := make_request_write(true, true, true, 10, 11, true, true, authorized, true, false)
	written := false
	return make_request_finish(true, ok && written)
}

fn make_cancel_during_hook(authorized bool) int
	ensures
		result == 1
{
	ok := make_request_write(true, true, true, 10, 11, true, true, authorized, true, true)
	return make_request_finish(true, ok)
}

fn make_decline_without_preparation(member bool, any_choice bool) bool
	ensures
		result == (member && any_choice)
{
	return make_request_write(member, any_choice, true, 10, 11, false, false, false, false, false)
}

fn make_conflicting_interface(exact bool) bool
	ensures
		!result
{
	compatible := make_request_interface(true, true, false)
	return make_request_match(2, true, exact, true, compatible)
}
