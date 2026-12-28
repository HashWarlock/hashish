module contracts

pub fn bridge_retire_step(last i64) bool
	ensures
		result
{
	hello := bridge_next(last, false)
	if hello == 0 { return true }
	return !bridge_ack(hello, last, false) && bridge_ack(hello, hello, false)
		&& !bridge_ack(hello, hello, true) && bridge_next(hello, true) == 0
}

pub fn bridge_depart_step(sequence i64, frames int, live bool, size int) bool
	ensures
		result
{
	return !bridge_ready(false, true, true, true, frames, sequence)
		&& !bridge_ready(true, false, true, true, frames, sequence)
		&& !bridge_accept(false, live, true, true, true, size)
		&& !bridge_accept(true, live, false, true, true, size)
}

pub fn bridge_paint_step(before i64, current i64) bool
	ensures
		result
{
	if !bridge_update(true, false, before, current) { return true }
	return !bridge_update(false, true, current, before)
		&& !bridge_ready(true, true, true, true, 1, current)
		&& bridge_ready(true, true, true, true, 2, current)
}

pub fn bridge_retry_step(crash bool, gone bool, measured bool) bool
	ensures
		result
{
	return bridge_recover(false, crash, gone) != 0 && bridge_recover(true, crash, gone) == 0
		&& bridge_failure(false, true, false, false) == 3
		&& !bridge_show(true, measured, true, true, true)
		&& bridge_login(false, false, true, false) == 2
		&& bridge_login(false, false, true, true) == 4
}

pub fn relay_off_step(present bool, locked bool, token i64, size int) bool
	ensures
		result
{
	on := relay_manage(false, present, true, true, locked)
	connected := relay_live(on, true, true, true, token, token)
	return !relay_channel(connected, true, true, false, 0)
		&& relay_send(connected, true, true, false, 0, size) == -1
}

pub fn relay_removed_step(owner bool, user bool, guest bool, token i64, size int) bool
	ensures
		result
{
	report := relay_member(owner, user, guest, false, true)
	live := relay_live(true, true, false, true, token, token)
	return report == 0 && relay_principal(true, false, false, true, false, false, report == 1) == 0
		&& relay_principal(false, false, true, false, false, false, report == 2) == 0
		&& relay_send(live, true, true, false, 0, size) == -1
}

pub fn relay_retry_step(length int) bool
	ensures
		result
{
	if relay_pair(true, length, true, false, false) != 1 { return true }
	return relay_pair(true, length, true, true, false) == 2
		&& relay_pair(true, length, true, true, true) == 0
		&& relay_pair(true, length, false, false, false) == 0
}

pub fn relay_flow_step(pending int, size int) bool
	ensures
		result
{
	sent := relay_send(true, true, true, false, pending, size)
	if sent < 0 { return true }
	return relay_credit(sent, size) == pending && relay_credit(sent, sent) == 0
		&& relay_send(true, true, true, true, sent, 1) == -1
}

pub fn relay_stale_step(previous i64) bool
	ensures
		result
{
	next := bridge_next(previous, false)
	if next == 0 { return true }
	return !relay_live(true, true, true, true, next, previous)
		&& relay_live(true, true, true, true, next, next)
		&& !relay_live(true, true, true, false, next, next)
}
