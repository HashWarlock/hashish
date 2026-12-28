module contracts

// Exactly one fresh suffix after a retransmit. A second delivery at
// the resulting end can never reach either parser or program.
pub fn tty_duplicate_step(offset i64, size int, next i64) bool
	ensures
		result
{
	drop := tty_prefix(offset, size, next)
	if drop < 0 || drop == i64(size) { return true }
	if offset < 0 || size < 0 || size > 8388608 || offset > 9007199254740991 - i64(size) { return false }
	end := offset + i64(size)
	if end <= next { return false }
	return tty_prefix(offset, size, end) == i64(size)
}

// A reattached device must never answer a query before its live offset.
pub fn tty_replay_step(offset i64, size int, live i64) bool
	ensures
		result
{
	silent := tty_prefix(offset, size, live)
	if silent < 0 || silent == i64(size) { return true }
	return offset + silent >= live && silent < i64(size)
}

// No delivery from a previous feed, even if the same program survived.
pub fn tty_stale_step(old i64) bool
	ensures
		result
{
	next := tty_epoch(old)
	if next == 0 { return true }
	return !tty_feed(true, next, old, false, false) && tty_feed(true, next, next, false, false)
		&& !tty_feed(false, next, next, false, false) && !tty_feed(true, next, next, true, false)
		&& !tty_feed(true, next, next, false, true)
}

pub fn tty_driver_step(previous i64, use bool, alone bool) bool
	ensures
		result
{
	next := tty_epoch(previous)
	if next == 0 || !tty_take_drive(true, use, true, alone, false, false) { return true }
	return tty_resize(true, use, true, next, next, true)
		&& !tty_resize(true, use, true, next, previous, true)
		&& !tty_resize(true, use, false, next, next, true)
		&& !tty_resize(true, false, true, next, next, true)
}

// A revoked grant, failed watch or downgraded viewer strands queued keys.
pub fn tty_offline_step(id i64, read bool, use bool, live bool, failed bool, size int) bool
	ensures
		result
{
	if tty_input(true, true, false, size) != 1 { return true }
	allowed := tty_access(read, true, use, live, failed) == 0
	return !tty_resume_key(id, id, allowed, true) || (read && use && live && !failed)
}

pub fn tty_retained_step(first i64, end i64, capacity int, cursor i64) bool
	ensures
		result
{
	start := tty_oldest(first, end, capacity)
	if start < 0 { return true }
	begin := tty_read_at(start, end, cursor)
	if begin < 0 { return true }
	return begin >= start && begin >= end - i64(capacity)
}

pub fn tty_client_stop_step(connected bool, valid bool, phase int, length int) bool
	ensures
		result
{
	stopping := tty_client_active(connected,valid,true,false)
	stopped := tty_client_active(connected,valid,false,true)
	return tty_client_input(stopping,phase,length,true) == 0
		&& tty_client_input(stopped,phase,length,true) == 0
}

pub fn tty_client_prompt_step(length int) bool
	ensures
		result
{
	active := tty_client_active(true,true,false,false)
	return tty_client_input(active,1,length,true) != 1
		&& tty_client_input(active,2,length,true) == 0
		&& tty_client_input(active,0,length,false) == 0
}
