module contracts

// Pi Chord's allocator saturates one step earlier than MemoryStorage.
// Explicit records may use the sentinel, but minting must never issue it.
pub fn store_raise(next i64, id i64) i64
	requires
		next >= 2 && next <= 9007199254740991
		id >= -9007199254740991 && id <= 9007199254740991
	ensures
		result >= next && result <= 9007199254740991
		result > id || (result == id && id == 9007199254740991)
		result == next || result == id + 1 || result == 9007199254740991
{
	if id < next { return next }
	if id == 9007199254740991 { return id }
	return id + 1
}

// A replica can accept only the immediate successor, including its
// allocator watermark. The first commit declares the tables exactly once.
pub fn store_successor(head i64, seq i64, floor i64, next i64, declaration bool) bool
	ensures
		result == (head >= 0 && head < 65536 && seq == head + 1
			&& floor >= 2 && next >= floor && next <= 9007199254740991
			&& declaration == (head == 0))
		!result || (seq > head && seq <= 65536 && next >= 2)
{
	if head < 0 || head >= 65536 || seq != head + 1 { return false }
	if floor < 2 || next < floor || next > 9007199254740991 { return false }
	return declaration == (head == 0)
}

// Source publication and replica import are mutually exclusive. Both
// require a live handle and the exact expected sequence.
pub fn store_publish(closed bool, writable bool, replica bool, importing bool, head i64, expected i64) bool
	ensures
		result == (!closed && writable && replica == importing && head == expected
			&& head >= 0 && head < 65536 && (importing || head > 0))
		!result || (importing == replica && writable && !closed)
{
	if closed || !writable || replica != importing || head != expected { return false }
	return head >= 0 && head < 65536 && (importing || head > 0)
}

// No prefix of a replica transfer may become visible. A source series
// may publish only its accepted prefix, after the native transaction.
pub fn store_visible(importing bool, requested int, accepted int, committed bool) int
	ensures
		result >= 0 && result <= 64
		(result > 0) == (committed && requested >= 1 && requested <= 64
			&& accepted > 0 && accepted <= requested && (!importing || requested == accepted))
		result == 0 || result == accepted
		!importing || result == 0 || result == requested
{
	if !committed || requested < 1 || requested > 64 || accepted < 1 || accepted > requested { return 0 }
	if importing && accepted != requested { return 0 }
	return accepted
}

// Recover a single logical Durable batch across physical Chord revisions.
// All pieces except the last contain exactly 720 KiB before base64 encoding.
// A nonempty series can publish only after the final byte arrived in order.
pub fn store_fragment(total int, used int, offset int, bytes int, same bool) int
	ensures
		result >= 0 && result <= 2
		(result > 0) == (same && total > 1048571 && total <= 16781312
			&& offset == used && used >= 0 && used < total && bytes > 0 && bytes <= 737280
			&& bytes <= total - used && (bytes == 737280 || bytes == total - used))
		result != 1 || (bytes == 737280 && used + bytes < total)
		result != 2 || (same && used + bytes == total && offset == used)
{
	if !same || total <= 1048571 || total > 16781312 || used < 0 || used >= total
		|| offset != used || bytes < 1 || bytes > 737280 || bytes > total - used { return 0 }
	if bytes == total - used { return 2 }
	return if bytes == 737280 { 1 } else { 0 }
}

pub fn store_group_head(expected int, head int, count int) int
	ensures
		(result != -1) == (head == expected && head >= 1 && count >= 2 && count <= 23
			&& head <= 2147483647 - count)
		result == -1 || (result == head + count && result > expected && result <= 2147483647)
{
	if head != expected || head < 1 || count < 2 || count > 23 || head > 2147483647 - count {
		return -1
	}
	return head + count
}
