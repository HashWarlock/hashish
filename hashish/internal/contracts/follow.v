module contracts

// The reader accepts only one hold and one plain root at a time. Chord's
// envelope decoder has already checked the underlying tuple types.
pub fn follow_member(initial bool, tag string, records int, hold i64, width int, fresh int,
	members int, index i64, codec i64) bool
	ensures
		result == (records == 1 && hold == 1 && fresh == 0 && members == 1 && index == 0
			&& codec == 0 && ((initial && tag == 'b' && width == 3)
				|| (!initial && tag == 's' && width == 2)))
{
	if records != 1 || hold != 1 || fresh != 0 || members != 1 || index != 0 || codec != 0 {
		return false
	}
	if initial { return tag == 'b' && width == 3 }
	return tag == 's' && width == 2
}

// -1 rejects the page. 0 acknowledges a duplicate empty greeting on
// reconnect. 1 requires a successful output write before acknowledgement.
pub fn follow_offer(cursor int, through int, advertised i64, initial bool, delivered bool) int
	ensures
		result >= -1 && result <= 1
		(result >= 0) == (cursor >= 0 && through > 0 && through <= 2147483647 && through >= cursor && through - cursor <= 16
			&& advertised == through && (initial || through > cursor))
		(result == 0) == (result >= 0 && delivered && cursor == through)
		result != 0 || (initial && delivered && cursor > 0)
		result != 1 || (advertised >= cursor && advertised <= 2147483647)
{
	if cursor < 0 || through <= 0 || through > 2147483647 || through < cursor || through - cursor > 16
		|| advertised != through || (!initial && cursor == through) { return -1 }
	if delivered && through == cursor { return 0 }
	return 1
}

// Commit only a complete write for the current link. A failed ack after
// this point can still resume from the revision already sent to the caller.
pub fn follow_commit(active u64, sender u64, cursor int, through int, bytes int, written int) (ack bool, next int)
	ensures
		ack == (active != 0 && sender == active && cursor >= 0 && through > 0 && through <= 2147483647 && through >= cursor
			&& through - cursor <= 16 && bytes > 0 && bytes <= 512 && bytes == written)
		(ack && next == through) || (!ack && next == cursor)
		next >= cursor
{
	if active == 0 || sender != active || cursor < 0 || through <= 0 || through > 2147483647 || through < cursor
		|| through - cursor > 16 || bytes <= 0 || bytes > 512 || written != bytes {
		return false, cursor
	}
	return true, through
}

// Bound encoded frames before appending a chunk. Permit one final CR
// while awaiting LF. The decoder independently caps the decoded bytes.
pub fn follow_buffer(buffered int, added int) bool
	ensures
		result == (buffered >= 0 && added >= 0 && buffered <= 5592409 && added <= 5592409
			&& buffered + added <= 5592409)
		!result || (buffered <= 5592409 && added <= 5592409)
{
	if buffered < 0 || added < 0 || added > 5592409 { return false }
	return buffered <= 5592409 - added
}

// Deny a diagnostic or an explicit failure. A disappearing peer can
// retry up to five times without a valid page. Offline is user initiated
// and pauses the timer without consuming the transport failure budget.
pub fn follow_retry(failures int, offline bool, diagnostic bool, status int) (allowed bool, next int)
	ensures
		allowed == (failures >= 0 && failures <= 5 && !diagnostic && (status == -1 || status == 0)
			&& (offline || failures < 5))
		((!allowed || offline) && next == failures) || (allowed && !offline && next == failures + 1)
		!allowed || (next >= 0 && next <= 5)
{
	if failures < 0 || failures > 5 || diagnostic || status < -1 || status > 0 { return false, failures }
	if offline { return true, failures }
	if failures == 5 { return false, failures }
	return true, failures + 1
}
