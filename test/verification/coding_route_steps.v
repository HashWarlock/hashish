module contracts

pub fn coding_reveal_step(entry i64, workspace bool, conversation bool, app bool) bool
	ensures
		result
{
	before := coding_reveal(true, true, true, true, true, entry, entry)
	after := coding_reveal(true, true, workspace, app, conversation, entry, entry)
	return (after == 0 || after == before) && ((workspace && app && conversation) || after == 0)
}

pub fn coding_stale_close_step(replaced bool) bool
	ensures
		result
{
	closed := coding_dismiss(true, !replaced)
	still_open := !closed
	return still_open == replaced && !coding_dismiss(still_open, !replaced)
}
