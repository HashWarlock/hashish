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
pub fn link_command(tag string, fields int, bound bool, outstanding bool, same bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (tag == 'H' && fields == 7 && !bound && !outstanding)
		(result == 2) == (tag == 'a' && fields == 1 && bound && outstanding)
		(result == 3) == (tag == 'R' && fields == 2 && bound && same)
{
	if tag == 'H' && fields == 7 && !bound && !outstanding { return 1 }
	if tag == 'a' && fields == 1 && bound && outstanding { return 2 }
	if tag == 'R' && fields == 2 && bound && same { return 3 }
	return 0
}

pub fn link_page(since int, count int, initial bool) bool
	ensures
		result == (since >= 0 && count >= 0 && count <= 16 && since <= 2147483647 - count
			&& (count > 0 || (initial && since > 0)))
{
	if since < 0 || count < 0 || count > 16 { return false }
	if count == 0 { return initial && since > 0 && since <= 2147483647 }
	return since <= 2147483647 - count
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
