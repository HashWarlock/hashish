module contracts

// Leave a slot for the search declaration and a turn for an explicit read.
pub fn discovery_allowed(approved bool, consent bool, digest_matches bool, limit int, available int) bool
	ensures
		result == (approved && consent && digest_matches && limit >= 2 && limit <= 4
			&& available >= 1 && available <= 31)
{
	return approved && consent && digest_matches && limit >= 2 && limit <= 4
		&& available >= 1 && available <= 31
}

// Count only saved catalog aliases, excluding the search declaration.
// Missing consent admits no saved alias. Initial offers are exact.
pub fn discovery_prefix(combined bool, saved int, offered int, initial bool) bool
	ensures
		result == (saved >= 0 && saved <= 31 && combined == (saved > 0)
			&& offered > saved && offered <= 32 && (!initial || offered == saved + 1))
{
	if saved < 0 || saved > 31 || combined != (saved > 0) { return false }
	return offered > saved && offered <= 32 && (!initial || offered == saved + 1)
}

// A read is available only after its declaration has been offered. The
// host also replays the search to check the exact result and its order.
pub fn discovered_read(position int, available int) bool
	ensures
		result == (position >= 1 && position <= 31 && available >= position && available <= 63)
{
	return position >= 1 && position <= 31 && available >= position && available <= 63
}

// The caller also validates UTF-8 and rejects whitespace-only queries.
pub fn discovery_query(bytes int, limit int) bool
	ensures
		result == (bytes >= 1 && bytes <= 500 && limit >= 1 && limit <= 8)
{
	return bytes >= 1 && bytes <= 500 && limit >= 1 && limit <= 8
}
