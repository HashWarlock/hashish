module contracts

fn dialog_block_subtree(present bool, pending bool) bool
	ensures
		result
{
	return dialog_row(true, false, true, present, false, false, pending) == 1
		&& dialog_row(true, true, false, present, false, false, pending) == 0
		&& !dialog_here(true, true, true, false, pending)
}

fn dialog_thing_in_leaf(available bool) bool
	ensures
		result
{
	return (dialog_row(false, true, false, available, false, false, false) == 3) == available
		&& dialog_row(false, true, false, true, true, false, false) == 1
		&& !dialog_ready(false, true, true, true, true, false, true, false, false)
}

fn dialog_new_choice(revisit bool) bool
	ensures
		result
{
	return dialog_reset(true, revisit, false)
		&& !dialog_reply(true, 3, 1, false, false)
		&& !dialog_reply(true, 3, 2, false, false)
		&& !dialog_ready(true, false, true, true, true, true, false, false, false)
}

fn dialog_report_only(replaced bool) bool
	ensures
		result
{
	reset := dialog_reset(false, false, replaced)
	return dialog_offer(true, true, !reset, true, false) == replaced
		&& !dialog_offer(false, true, false, true, false)
		&& !dialog_offer(true, true, false, false, false)
}

fn dialog_revoke_before_submit(current bool) bool
	ensures
		result
{
	ready := dialog_ready(true, true, true, current, true, true, false, false, false)
	return !dialog_submit(ready, true, false, false, false)
		&& !dialog_submit(ready, false, true, false, false)
		&& !dialog_submit(ready, true, true, true, false)
}

fn dialog_late_failure(active bool) bool
	ensures
		result
{
	return !dialog_step(true, true, active, true)
		&& dialog_finish(active, true, true) != 1
		&& !dialog_submit(true, true, true, false, true)
		&& !dialog_ready(true, true, true, true, true, true, false, false, true)
}

fn dialog_cancelled_read(changed bool, active bool) bool
	ensures
		result
{
	return !dialog_reply(active, 1, 1, true, changed)
		&& !dialog_reply(active, 1, 1, false, true)
		&& !dialog_again(changed, true, false, 0)
		&& !dialog_again(changed, true, active, 3)
}

fn dialog_back_during_move(moved bool) bool
	ensures
		result
{
	return dialog_finish(false, moved, false) == 0
		&& !dialog_step(moved, true, false, false)
		&& !dialog_step(false, true, true, false)
		&& !dialog_step(moved, false, true, false)
}
