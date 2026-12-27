module contracts

// The validated projection stays private until the fresh-object commit
// succeeds. A lost race must not report a successful restore.
pub fn restore_archive_step(replica bool, revision int, empty bool, writer bool, head i64,
	next i64, count int, writes i64, valid bool, committed bool) i64
	ensures
		(result > 0) == (writer && !replica && revision == 0 && empty && valid && committed
			&& head >= 1 && head <= 65536 && next >= 2 && next <= 9007199254740991
			&& count >= 2 && count <= 65536 && writes == i64(count) - 2)
		result == 0 || result == head
{
	if !archive_target(replica, revision, empty, writer) { return 0 }
	if !archive_manifest(1, 4, head, next, count, writes) || !valid || !committed { return 0 }
	return head
}

// The first post-import commit is the immediate successor and exposes
// exactly one outbox packet at the archive boundary.
pub fn resume_archive_step(head i64, next i64, expected i64, cursor i64, committed bool) int
	requires
		head >= 1
		head <= 65536
		next >= 2
		next <= 9007199254740991
	ensures
		(result == 1) == (expected == head && head < 65536 && committed && cursor == head)
		(result == 0) == (expected == head && head < 65536 && committed && cursor == head + 1)
		result >= -1 && result <= 1
{
	if !store_publish(false, true, false, false, head, expected) || !committed { return -1 }
	if !store_successor(head, head + 1, next, next, false) { return -1 }
	offset := archive_offset(head, head + 1, cursor)
	if offset < 0 { return -1 }
	return 1 - offset
}
