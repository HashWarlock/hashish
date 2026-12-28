module contracts

// A new connection is required to change from observing to typing or
// vice versa. The host separately checks the exact target and expiry.
pub fn terminal_grant(readable bool, initial_use bool, current_use bool, typing bool,
	restored bool, live bool) bool
	ensures
		result == (readable && live && initial_use == current_use
			&& (!typing || (restored && current_use)))
		!result || !typing || (initial_use && current_use && restored)
{
	if !live || !readable || initial_use != current_use { return false }
	return !typing || (initial_use && restored)
}

// Validate the entire operation before queueing any part of a snapshot.
// A byte delivery uses one slot, a snapshot uses reset, bytes and restored.
pub fn terminal_capacity(slots int, pending int, bytes int, snapshot bool) bool
	ensures
		result == (slots >= 0 && slots <= 65535 && (!snapshot || slots <= 65533)
			&& pending >= 0 && pending <= 8388608 && bytes >= 0 && bytes <= 8388608 - pending)
		!result || pending + bytes <= 8388608
{
	if slots < 0 || slots >= 65536 || (snapshot && slots > 65533) { return false }
	if pending < 0 || pending > 8388608 || bytes < 0 { return false }
	return bytes <= 8388608 - pending
}

pub fn terminal_size(columns int, rows int) bool
	ensures
		result == (columns >= 1 && columns <= 4096 && rows >= 1 && rows <= 4096)
{
	return columns > 0 && rows > 0 && columns <= 4096 && rows <= 4096
}

// -1 rejects an invalid offset. A zero length delivery still consumes one
// queue slot. The parser receives at most 64 KiB in one call.
pub fn terminal_slice(length int, offset int) int
	ensures
		(result == -1) == (length < 0 || length > 8388608 || offset < 0 || offset > length)
		result >= -1 && result <= 65536
		result < 0 || offset + result <= length
		result < 0 || (result == 0) == (offset == length)
		result < 0 || result == 65536 || offset + result == length
{
	if length < 0 || length > 8388608 || offset < 0 || offset > length { return -1 }
	if length - offset > 65536 { return 65536 }
	return length - offset
}

pub fn terminal_frame(ready bool, queued bool, steps int, elapsed i64) bool
	ensures
		result == (ready && queued && steps >= 0 && steps < 1024 && elapsed >= 0
			&& (steps == 0 || elapsed < 8000000))
{
	if !ready || !queued || elapsed < 0 || steps < 0 || steps >= 1024 { return false }
	return steps == 0 || elapsed < 8000000
}

// Only move bytes from pending to due after successful parsing or an
// explicit same-connection snapshot replacement. Never credit a resize.
pub fn terminal_credit(pending int, due int, count int) int
	ensures
		(result == -1) == (pending < 0 || pending > 8388608 || due < 0 || due >= 65536
			|| count < 0 || count > pending)
		result >= -1 && result <= 8454143
		result < 0 || result == due + count
		result < 0 || result + (pending - count) == pending + due
{
	if pending < 0 || pending > 8388608 || due < 0 || due >= 65536 { return -1 }
	if count < 0 || count > pending { return -1 }
	return due + count
}

// Absolute deadlines are unnecessary. The elapsed time starts at the
// first unacknowledged byte. An invalid clock must end the connection.
pub fn terminal_flush(due int, elapsed i64, live bool) int
	ensures
		result >= -1
		(result == -1) == (!live || due < 0 || due > 8454143 || elapsed < 0)
		(result > 0) == (live && elapsed >= 0 && due > 0 && due <= 8454143
			&& (due >= 65536 || elapsed >= 50000000))
		result <= 0 || result == due
{
	if !live || elapsed < 0 || due < 0 || due > 8454143 { return -1 }
	if due < 65536 && elapsed < 50000000 { return 0 }
	return due
}

// The producer tracks outstanding bytes relative to its latest snapshot.
// A peer can release at most the credit it has actually been sent.
pub fn terminal_remaining(owed i64, ack i64) i64
	ensures
		result >= -1
		(result == -1) == (owed < 0 || ack < 0)
		result < 0 || (result <= owed && result >= 0)
		result < 0 || (result == 0) == (ack >= owed)
		result <= 0 || result == owed - ack
{
	if owed < 0 || ack < 0 { return -1 }
	if ack >= owed { return 0 }
	return owed - ack
}

pub fn terminal_lag(owed i64, after_snapshot i64) i64
	ensures
		result >= -1
		(result == -1) == (owed < 0 || after_snapshot < 0)
		result < 0 || (result <= owed && result <= after_snapshot)
		result < 0 || result == owed || result == after_snapshot
{
	if owed < 0 || after_snapshot < 0 { return -1 }
	if owed < after_snapshot { return owed }
	return after_snapshot
}

// 0 streams, 1 pauses, 2 calls for a replacement snapshot.
pub fn terminal_flow(behind bool, lag i64) int
	ensures
		result >= -1
		(result == -1) == (lag < 0)
		(result == 0) == (lag >= 0 && !behind && lag <= 262144)
		(result == 1) == ((!behind && lag > 262144) || (behind && lag > 65536))
		(result == 2) == (behind && lag >= 0 && lag <= 65536)
{
	if lag < 0 { return -1 }
	if behind && lag <= 65536 { return 2 }
	if behind || lag > 262144 { return 1 }
	return 0
}

// 0 leaves the event and sticky state alone. 1 consumes sticky state
// but delegates the event. 2 asks the terminal to encode the key.
pub fn terminal_key_event(ime bool, shortcut bool, modifier bool, named bool, ctrl bool,
	alt bool, command bool) int
	ensures
		(result == 0) == (ime || shortcut || modifier)
		(result == 2) == (!ime && !shortcut && !modifier && (named || ctrl || alt) && !command)
		result >= 0 && result <= 2
{
	if ime || shortcut || modifier { return 0 }
	if command || (!named && !ctrl && !alt) { return 1 }
	return 2
}

pub fn terminal_clear(modified bool, enter bool, composing bool, units int) bool
	ensures
		result == (modified || enter || (!composing && units > 500))
{
	if modified || enter { return true }
	return units > 500 && !composing
}

// Replacement is computed in Unicode scalars. Limit the bytes in the
// combined write before allocating a repeated sequence.
pub fn terminal_repeat(count int, width int, extra int) bool
	ensures
		result == (count >= 0 && count <= 65536 && width >= 0 && width <= 16
			&& extra >= 0 && extra <= 65536 && count * width <= 65536 - extra)
{
	if count < 0 || count > 65536 || width < 0 || width > 16 { return false }
	if extra < 0 || extra > 65536 { return false }
	return count * width <= 65536 - extra
}

// Limit cumulative unacknowledged credit even across repeated resyncs.
// Keep the count exactly representable on both sides of a JS link.
pub fn terminal_bill(owed i64, size int) i64
	ensures
		result >= -1
		(result == -1) == (size < 0 || size > 8388608 || owed < 0
			|| owed > 9007199254740991 - i64(size))
		result < 0 || (result == owed + i64(size) && result <= 9007199254740991)
{
	if size < 0 || size > 8388608 || owed < 0 || owed > 9007199254740991 - i64(size) { return -1 }
	return owed + i64(size)
}
