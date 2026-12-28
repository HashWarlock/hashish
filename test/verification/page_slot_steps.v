module contracts

fn slot_rollback(place int) bool
	ensures
		result == (place > 2)
{
	replaced := slot_declaration(2, 1, 0, false)
	rolled_back := slot_declaration(3, 2, 2, false)
	return replaced == 2 && rolled_back == 2 && slot_declaration(place, 3, 3, true) >= 0
}

fn slot_skip_version() bool
	ensures
		result
{
	return slot_declaration(3, 1, 0, true) == 1 && slot_declaration(2, 3, 0, false) == -1
}

fn slot_before_signin(touched int) int
	ensures
		(result == 2) == (touched == 2)
		(result == 1) == (touched == 1)
		(result == 3) == (touched == 0)
{
	queued := slot_write(true, true, true, 0)
	return slot_flush(slot_record(true, 0) == 2, queued == 1, touched, true)
}

fn slot_preserve_unread(keep bool) bool
	ensures
		result
{
	victim := slot_eviction(true, false, keep, true, true)
	return victim > slot_eviction(true, false, keep, true, false)
		&& slot_adopt(true, true, true, true, true) == 1
}

fn slot_no_stale_writes(queued bool) bool
	ensures
		result
{
	return slot_write(false, true, true, 2) == -1 && slot_flush(queued, false, 2, true) == 0
		&& !slot_signal(false, queued, true)
}

fn slot_foreign_record(keep bool, pending bool) bool
	ensures
		result
{
	return slot_eviction(false, false, keep, pending, true) == -1
		&& slot_eviction(true, true, keep, pending, true) == -1
}

fn slot_denied_directory(same bool, read bool, visible bool) bool
	ensures
		result == (same && read && visible)
{
	allowed := slot_directory(true, same, true, read)
	scope := slot_partition(true, same, true, false, allowed)
	return slot_display(allowed && scope, true, visible) == 2
}
