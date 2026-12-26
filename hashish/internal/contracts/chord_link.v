module contracts

// The protocol treats closed as a relay notification. A peer can never
// override the origin of the handshake, heartbeat or revocation.
pub fn link_origin(tag string, wrapped bool) bool
	ensures
		result == ((tag != 'C' || wrapped) && (!wrapped
			|| (tag != 'h' && tag != 'p' && tag != 'P' && tag != 'V')))
{
	if tag == 'C' { return wrapped }
	if !wrapped { return true }
	return tag != 'h' && tag != 'p' && tag != 'P' && tag != 'V'
}

// A segment must fit fully in the remaining bytes. Test the length in its
// original integer width before any narrowing or offset addition.
pub fn link_segment(offset int, total int, size i64) bool
	ensures
		result == (offset >= 0 && total >= offset && total <= 4194304 && size >= 0
			&& size <= total - offset)
		!result || (size <= 4194304 && offset <= 4194304)
{
	if offset < 0 || total < offset || total > 4194304 || size < 0 { return false }
	return size <= total - offset
}

pub fn link_carrier(keys int, name int, value int, printable bool) bool
	ensures
		result == (keys >= 1 && keys <= 8 && name >= 1 && name <= 256
			&& value >= 0 && value <= 256 && printable)
{
	return printable && keys > 0 && keys <= 8 && name > 0 && name <= 256
		&& value >= 0 && value <= 256
}

// A single remote reader has exactly one outstanding page. A release
// applies to that same binding, including when a page is awaiting its ack.
pub fn link_command(tag string, fields int, bound bool, outstanding bool, same bool,
	cursor int, offered int) (action int, acknowledged int)
	ensures
		action >= 0 && action <= 3
		(action == 1) == (tag == 'H' && fields == 7 && !bound && !outstanding)
		(action == 2) == (tag == 'a' && fields == 1 && bound && outstanding && cursor >= 0
			&& offered > 0 && offered >= cursor && offered - cursor <= 16)
		(action == 3) == (tag == 'R' && fields == 2 && bound && same)
		(action == 2 && acknowledged == offered) || (action != 2 && acknowledged == cursor)
		acknowledged >= cursor
{
	if tag == 'H' && fields == 7 && !bound && !outstanding { return 1, cursor }
	if tag == 'R' && fields == 2 && bound && same { return 3, cursor }
	if tag == 'a' && fields == 1 && bound && outstanding && cursor >= 0
		&& offered > 0 && offered >= cursor && offered - cursor <= 16 {
		return 2, offered
	}
	return 0, cursor
}

// The owner may read a page only with a free window. Return the next
// empty-poll deadline, 0 to wait, or -1 for an unrepresentable deadline.
pub fn link_poll(bound bool, outstanding bool, now i64, due i64) i64
	ensures
		(result == 0) == (!bound || outstanding || now < due)
		(result == -1) == (bound && !outstanding && now >= due && (due < 0 || now > 9223372036854774807))
		result == 0 || result == -1 || (result > now && result == now + 1000 && now >= 0)
{
	if !bound || outstanding || now < due { return 0 }
	if due < 0 || now > max_i64 - 1000 { return -1 }
	return now + 1000
}

// -1 rejects a mismatched or unrepresentable page. 0 waits for changes.
// A positive revision is an offer only, including an empty first snapshot.
pub fn link_page(since int, source i64, count int, initial bool) int
	ensures
		result >= -1 && result <= 2147483647
		(result >= 0) == (since >= 0 && source == since && count >= 0 && count <= 16
			&& since <= 2147483647 - count && (count > 0 || !initial || since > 0))
		(result == 0) == (result >= 0 && count == 0 && !initial)
		result <= 0 || (result == since + count && result >= since && result - since <= 16)
{
	if since < 0 || source != since || count < 0 || count > 16 || since > 2147483647 - count { return -1 }
	if count == 0 {
		if !initial { return 0 }
		if since == 0 { return -1 }
	}
	return since + count
}

pub fn link_revision(since int, index int, revision i64) bool
	ensures
		result == (since >= 0 && index >= 0 && index < 16 && since <= 2147483646 - index
			&& revision == since + index + 1)
		!result || (revision > since && revision <= 2147483647)
{
	if since < 0 || index < 0 || index >= 16 || since > 2147483646 - index { return false }
	return revision == since + index + 1
}

// The threshold applies to the UTF-8 byte length at the origin. A peer
// may always receive the uncompressed representation, even when enabled.
pub fn link_deflate(plain int, packed int, enabled bool) bool
	ensures
		result == (enabled && plain > 16384 && plain <= 4194304 && packed > 0 && packed < plain)
		!result || (packed < 4194304 && plain >= 16385)
{
	if !enabled || plain <= 16384 || plain > 4194304 { return false }
	return packed > 0 && packed < plain
}
