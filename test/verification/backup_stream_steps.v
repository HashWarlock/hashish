module contracts

fn upload_foreign_session(available bool, copy_ok bool) int
	ensures
		result == 0
{
	return backup_scope(available, false, false, copy_ok)
}

fn upload_newer_slot(available bool, expired bool, size int) int
	ensures
		result == 0
{
	return upload_action(true, false, available, expired, size)
}

fn upload_full_buffer(pending int, part int) int
	requires
		pending >= 0
		pending < 1048576
		part > 0
	ensures
		result > pending && result <= 1048576
		result == 1048576 || result == pending + part
{
	return pending + upload_take(pending, part)
}

fn upload_after_change(unlocked bool, exists bool, enabled bool, target bool) int
	ensures
		result == 1
{
	auth := upload_permission(enabled, unlocked, exists, target, false)
	return upload_action(true, true, auth == 3, false, 0)
}

fn upload_abandoned(last i64) int
	requires
		last >= 0
		last <= 9223372036854715807
	ensures
		result == 1
{
	return upload_action(true, true, true, upload_expired(last, last + 60000, 60000), 0)
}

fn upload_policy_race(active bool, exists bool, target bool) bool
	ensures
		!result
{
	start := upload_permission(active, true, exists, target, true)
	end := upload_permission(active, false, exists, target, true)
	return upload_publish(end == 3, true, start == 3, false)
}

fn upload_no_replace(active bool, intact bool, done bool) bool
	ensures
		!result
{
	return upload_publish(active, intact, done, true)
}

fn upload_untrusted_handle(worker bool, person bool, name bool, method int, segmented bool) bool
	requires
		method >= 3
	ensures
		!result
{
	return upload_admit(worker, person, name, true) && upload_member(method, segmented, false)
}

fn upload_forged_session(worker bool, named bool) bool
	ensures
		!result
{
	return upload_admit(worker, false, named, false)
}
