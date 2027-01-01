module contracts

// A transfer pins Use or the exact ordered list of readable folders.
// Never extend a transfer through a role change in either direction.
pub fn transfer_reach(before bool, now bool, folders bool) bool
	ensures
		result == (before == now && (before || folders))
		!result || (before == now && (now || folders))
{
	return before == now && (before || folders)
}

pub fn upload_length(declared i64) int
	ensures
		result == 200 || result == 400 || result == 413
		(result == 200) == (declared >= -1 && declared <= (i64(2147483647) + 1))
		(result == 413) == (declared > (i64(2147483647) + 1))
{
	if declared < -1 { return 400 }
	if declared > (i64(2147483647) + 1) { return 413 }
	return 200
}

// -1 means chunked. Check bounds by subtraction before adding any bytes.
// A zero-size read is EOF, even after the declared length is reached.
pub fn upload_part(declared i64, received i64, count int) int
	ensures
		result == 200 || result == 400 || result == 413
		result != 200 || (declared >= -1 && declared <= (i64(2147483647) + 1))
		result != 200 || (received >= 0 && count >= 0 && count <= 262144 && received <= (i64(2147483647) + 1) - count)
		result != 200 || declared == -1 || received <= declared - count
		result != 200 || count != 0 || declared == -1 || received == declared
		declared <= (i64(2147483647) + 1) || result == 413
		declared < -1 || declared > (i64(2147483647) + 1) || received < 0 || received > (i64(2147483647) + 1) || count < 0 || count > 262144 || received > (i64(2147483647) + 1) - count || (declared >= 0 && (received > declared - count || (count == 0 && received != declared))) || result == 200
{
	limit := i64(2147483647) + 1
	length := upload_length(declared)
	if length != 200 { return length }
	if received < 0 || count < 0 || count > 262144 { return 400 }
	if received > limit - count { return 413 }
	if declared != -1 && (received > declared - count || (count == 0 && received != declared)) {
		return 400
	}
	return 200
}

// Only a claimed, non-attachment ticket may replace a file. The publisher
// compares the original file identity and length again at publication.
pub fn upload_replace(bound bool, attachment bool, signed bool, use_machine bool, enabled bool) bool
	ensures
		result == (!bound || (!attachment && signed && use_machine && enabled))
		!result || !bound || (signed && enabled && use_machine && !attachment)
{
	return !bound || (!attachment && signed && use_machine && enabled)
}

// A missing ancestor is different from a conflict with the final name.
// Only an explicitly bound replacement may use an existing regular file.
pub fn upload_target(replacing bool, missing bool, file bool, parent_present bool) int
	ensures
		result == 200 || result == 404 || result == 409
		(result == 200) == (parent_present && missing != file && replacing == file)
		(result == 404) == !parent_present
		result != 200 || replacing || missing
{
	if !parent_present { return 404 }
	if missing == file || replacing != file { return 409 }
	return 200
}

pub fn upload_ready(status int, flushed bool, allowed bool, cancelled bool) int
	ensures
		result == 200 || result == 400 || result == 403 || result == 413 || result == 500
		(result == 200) == (status == 200 && flushed && allowed && !cancelled)
		allowed || result == 403
		!allowed || !cancelled || result == 400
		!allowed || cancelled || status != 413 || result == 413
{
	if !allowed { return 403 }
	if cancelled { return 400 }
	if status == 413 { return 413 }
	if status != 200 && status != 500 { return 400 }
	if !flushed || status == 500 { return 500 }
	return 200
}

// Rename is the commit point. An unsynced directory or failed cleanup
// needs attention but must never turn a committed write into a retry.
pub fn upload_outcome(status int, renamed bool) int
	ensures
		(result == 200) == renamed
		renamed || status == 200 || result == status
		renamed || status != 200 || result == 409
{
	if renamed { return 200 }
	return if status == 200 { 409 } else { status }
}

// 0 complete, 1 published with a durability warning, 2 cleanup failed.
pub fn upload_warning(renamed bool, finished bool) int
	ensures
		(result == 0) == finished
		(result == 1) == (renamed && !finished)
		(result == 2) == (!renamed && !finished)
{
	if finished { return 0 }
	return if renamed { 1 } else { 2 }
}

pub fn upload_changed(committed bool, machine bool, file bool, folder bool) bool
	ensures
		result == (committed && machine && (file || folder))
		!result || (committed && machine)
{
	return committed && machine && (file || folder)
}

// Name checks and explicit confirmation share the same gate. A later
// request may wait for the same path, never run beside its predecessor.
// 0 denied, 1 ask, 2 wait, 3 ready.
pub fn upload_choice(open bool, use_machine bool, exists bool, busy bool,
	confirmed bool, may_replace bool) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == (open && use_machine && !busy && ((!exists && !confirmed) || (confirmed && may_replace)))
		(result == 2) == (open && use_machine && confirmed && may_replace && busy)
		(result == 1) == (open && use_machine && !confirmed && (exists || busy))
		result != 3 || !exists || (confirmed && may_replace)
{
	if !open || !use_machine { return 0 }
	if confirmed {
		if !may_replace { return 0 }
		if busy { return 2 }
	} else if exists || busy {
		return 1
	}
	return 3
}

pub fn upload_continue(open bool, member bool, active bool, cancelled bool, offset i64,
	size i64, sent i64) bool
	ensures
		result == (open && member && active && !cancelled && offset >= 0 && offset <= sent && sent <= size && size <= (i64(2147483647) + 1))
		!result || (open && member && !cancelled && sent >= 0 && sent <= (i64(2147483647) + 1))
{
	return open && member && active && !cancelled && offset >= 0 && offset <= sent && sent <= size && size <= (i64(2147483647) + 1)
}
