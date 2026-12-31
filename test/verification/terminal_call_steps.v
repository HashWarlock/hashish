module contracts

fn terminal_replay_no_send(done bool) bool
	ensures
		result
{
	return window_call(true, true, done, true, true) != 1
		&& window_call(true, false, done, true, true) == 0
}

fn terminal_lost_answer() bool
	ensures
		result
{
	return window_call(true, true, true, true, true) == 2
		&& window_start(true, 7, 16) == 7 && window_cursor(16, 13) == 16
}

fn terminal_unconfirmed() bool
	ensures
		result
{
	return window_outcome(false, false, true) == 0 && window_outcome(true, true, true) == 0
		&& window_call(true, true, false, true, true) == 3
		&& window_call(true, true, false, false, true) == 2
}

fn terminal_refusal() bool
	ensures
		result
{
	return window_outcome(false, true, true) == 1 && window_outcome(true, false, false) == 0
		&& window_call(false, false, false, true, true) == 1
}

fn terminal_dropped_role(epoch i64, newer i64) bool
	requires
		epoch != newer
	ensures
		result
{
	return !window_release(true, epoch, newer, 12, 10, 20)
		&& window_call(true, true, true, true, false) == 0
}

fn terminal_wrong_session() bool
	ensures
		result
{
	return !window_authorized(false, true, true, true, true, true, true, 1, 2, 1)
		&& !window_authorized(true, true, true, true, false, false, true, 1, 2, 1)
		&& !window_authorized(true, true, true, true, true, true, false, 1, 2, 1)
}

fn terminal_eight_running() bool
	ensures
		result
{
	return window_capacity(7, true) && !window_capacity(8, true) && window_capacity(8, false)
		&& window_opened(21, 21) == 22 && window_opened(11, 22) == 23
}

fn terminal_drop_old() bool
	ensures
		result
{
	return window_expiry(86400000) == 0 && window_expiry(86400001) == 1
		&& !window_unseen(false, true, 1999, 2000, 10, 11)
		&& window_unseen(false, true, 2000, 2000, 10, 11)
}

fn terminal_match_on_exit() bool
	ensures
		result
{
	return window_wait(true, true, false, true, false, false, false) == 1
		&& window_wait(true, false, false, true, false, false, false) == 3
		&& window_wait(false, false, false, false, true, false, true) == 5
}

fn terminal_late_visit(op int, busy bool, selected bool) bool
	ensures
		result
{
	return window_navigation(false, true, true, op, busy, selected) == 0
		&& window_navigation(true, false, true, op, busy, selected) == 0
}

fn terminal_busy_row() bool
	ensures
		result
{
	return window_navigation(true, true, true, 3, true, false) == 4
		&& window_navigation(true, true, true, 3, false, false) == 0
		&& window_navigation(true, true, true, 3, false, true) == 3
}

fn terminal_restart_closure() bool
	ensures
		result
{
	return window_retry(false, false, false, 1012) && window_retry(false, false, false, 4409)
		&& !window_retry(false, false, false, 4403) && !window_retry(false, false, true, 1012)
}

fn terminal_key_steps() bool
	ensures
		result
{
	return window_width(200, 300, 260) == 240 && window_key(200, 1) == 216
		&& window_key(5, -1) == 0 && window_key(200, -1) == 184
}
