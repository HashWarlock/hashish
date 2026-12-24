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

// The caller also validates UTF-8 and rejects whitespace-only queries.
pub fn discovery_query(bytes int, limit int) bool
	ensures
		result == (bytes >= 1 && bytes <= 500 && limit >= 1 && limit <= 8)
{
	return bytes >= 1 && bytes <= 500 && limit >= 1 && limit <= 8
}
