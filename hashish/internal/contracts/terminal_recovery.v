module contracts

// Absolute output offsets must be representable by the V host and by
// a JS transport. An advancing start beyond our cursor requires a reset.
// -1 rejects stale/truncated attachments, 0 continues and 1 resets.
pub fn tty_reconnect(seen bool, next i64, start i64, live i64) int
	ensures
		result >= -1 && result <= 1
		(result < 0) == (start < 0 || next < 0 || live < start || live < next
			|| live > 9007199254740991)
		result < 0 || (result == 1) == (!seen || start > next)
		result != 0 || (seen && start <= next && next <= live)
{
	if start < 0 || next < 0 || live < start || live < next || live > 9007199254740991 { return -1 }
	if !seen || start > next { return 1 }
	return 0
}

// An attachment lease only belongs to the matching live machine feed.
pub fn tty_feed(active bool, generation i64, token i64, ended bool, closed bool) bool
	ensures
		result == (active && generation > 0 && token == generation && !ended && !closed)
{
	if closed || ended || !active { return false }
	return token > 0 && token == generation
}

// How many bytes of a packet precede a boundary. Used for both duplicate
// removal and the prefix that must be rendered without answering queries.
pub fn tty_prefix(offset i64, size int, boundary i64) i64
	ensures
		result >= -1
		(result < 0) == (offset < 0 || boundary < 0 || boundary > 9007199254740991
			|| size < 0 || size > 8388608 || offset > 9007199254740991 - i64(size))
		result < 0 || result <= i64(size)
		result < 0 || (result == i64(size)) == (size == 0 || offset + i64(size) <= boundary)
		result < 0 || (result == 0) == (size == 0 || offset >= boundary)
		result < 0 || result == i64(size) || offset + result >= boundary
		result <= 0 || offset + result <= boundary
{
	if offset < 0 || boundary < 0 || boundary > 9007199254740991 || size < 0 || size > 8388608
		|| offset > 9007199254740991 - i64(size) { return -1 }
	if offset >= boundary { return 0 }
	if boundary - offset >= i64(size) { return i64(size) }
	return boundary - offset
}

// First byte still available after appending up to and excluding end.
pub fn tty_oldest(first i64, end i64, capacity int) i64
	ensures
		result >= -1
		(result < 0) == (first < 0 || end < first || end > 9007199254740991
			|| capacity < 1 || capacity > 1048576)
		result < 0 || (result >= first && result <= end && end - result <= i64(capacity))
		result < 0 || result == first || end - result == i64(capacity)
		result < 0 || end - i64(capacity) <= result
{
	if first < 0 || end < first || end > 9007199254740991 || capacity < 1 || capacity > 1048576 {
		return -1
	}
	if end - first > i64(capacity) { return end - i64(capacity) }
	return first
}

pub fn tty_read_at(first i64, end i64, cursor i64) i64
	ensures
		result >= -1
		(result < 0) == (first < 0 || end < first || end > 9007199254740991
			|| cursor < 0 || cursor > 9007199254740991)
		result < 0 || (first <= result && result <= end)
		result < 0 || cursor >= first || result == first
		result < 0 || cursor <= end || result == end
		result < 0 || cursor < first || cursor > end || result == cursor
{
	if first < 0 || end < first || end > 9007199254740991 || cursor < 0
		|| cursor > 9007199254740991 { return -1 }
	if cursor < first { return first }
	if cursor > end { return end }
	return cursor
}

// The two ring copies never cross the allocated buffer. The caller
// computes the index modulo the positive ring capacity.
pub fn tty_first_part(at int, count int, capacity int) int
	ensures
		result >= -1
		(result < 0) == (capacity < 1 || capacity > 1048576 || count < 0
			|| count > capacity || at < 0 || at >= capacity)
		result < 0 || (result <= count && at + result <= capacity && count <= at + result)
		result < 0 || result == count || at + result == capacity
{
	if capacity < 1 || capacity > 1048576 || count < 0 || count > capacity
		|| at < 0 || at >= capacity { return -1 }
	if capacity - at < count { return capacity - at }
	return count
}

// A failed or interrupted watch forces fresh authorization. Revoked or
// expired viewers are terminal. A role change always requires a new view.
pub fn tty_access(read bool, initial bool, current bool, live bool, failed bool) int
	ensures
		(result == 4403) == (!failed && (!read || !live))
		(result == 4409) == (failed || (read && live && initial != current))
		(result == 0) == (!failed && read && live && initial == current)
		result == 0 || result == 4403 || result == 4409
{
	if failed { return 4409 }
	if !live || !read { return 4403 }
	if initial != current { return 4409 }
	return 0
}

// A single user with Use drives automatically only when alone. Typing
// can take the drive. A retired drive number is never reused.
pub fn tty_take_drive(live bool, use bool, typing bool, alone bool, free bool, current bool) bool
	ensures
		result == (live && use && !current && (typing || (alone && free)))
{
	if !live || current || !use { return false }
	return typing || (free && alone)
}

pub fn tty_resize(live bool, use bool, owner bool, drive i64, asked i64, changed bool) bool
	ensures
		result == (live && use && owner && drive > 0 && drive == asked && changed)
{
	if !live || !use || !owner || !changed { return false }
	return asked > 0 && asked == drive
}

// 0 ignores the input, 1 holds one whole packet while offline, 2 writes.
pub fn tty_input(live bool, use bool, attached bool, size int) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!live || !use || size <= 0 || size > 65536)
		(result == 2) == (live && use && attached && size > 0 && size <= 65536)
{
	if !live || !use || size <= 0 || size > 65536 { return 0 }
	if attached { return 2 }
	return 1
}

// Return -1 for invalid accounting. Zero asks the caller to evict the
// oldest whole packet before trying again. Otherwise reserve the total.
pub fn tty_pending(held int, size int) int
	ensures
		result >= -1 && result <= 65536
		(result < 0) == (held < 0 || held > 65536 || size < 1 || size > 65536)
		result < 0 || (result == 0) == (held + size > 65536)
		result <= 0 || result == held + size
{
	if held < 0 || held > 65536 || size < 1 || size > 65536 { return -1 }
	if size > 65536 - held { return 0 }
	return held + size
}

// Retiring a viewer or losing Use also drops its deferred input. Never
// turn a later observer or a new socket for that principal into a sender.
pub fn tty_resume_key(owner i64, viewer i64, authorized bool, active bool) bool
	ensures
		result == (authorized && active && owner > 0 && viewer == owner)
{
	return authorized && active && viewer > 0 && owner == viewer
}

// Epochs for machine attachments, viewers and resizes cannot wrap or be
// rounded when they cross a JS bridge. Exhaustion refuses the operation.
pub fn tty_epoch(previous i64) i64
	ensures
		result >= 0 && result <= 9007199254740991
		(result == 0) == (previous < 0 || previous >= 9007199254740991)
		result == 0 || result == previous + 1
{
	if previous < 0 || previous >= 9007199254740991 { return 0 }
	return previous + 1
}

// Normal end is a final delivery. Retiring the server and removing
// the program invalidate queued frames. A restart permits reattachment.
pub fn tty_finish(removed bool, release bool, ended bool) int
	ensures
		(result == 4404) == removed
		(result == 1012) == (!removed && release)
		(result == 4000) == (!removed && !release && ended)
		(result == 0) == (!removed && !release && !ended)
{
	if removed { return 4404 }
	if release { return 1012 }
	if ended { return 4000 }
	return 0
}
