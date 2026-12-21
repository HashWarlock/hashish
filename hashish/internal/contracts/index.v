module contracts

// A generated catalog may still be incomplete. Sync only repairs stale
// derived data. It cannot supply missing business information.
pub fn catalog_status(generated bool, unchanged bool, missing int) (stale bool, complete bool)
	ensures
		stale == (!generated || !unchanged)
		complete == (generated && unchanged && missing == 0)
		!complete || !stale
{
	changed := !generated || !unchanged
	return changed, !changed && missing == 0
}

// The caller compares the stored value to a fresh "sha256:" + 64 hex digits.
pub fn snapshot_readable(stale bool, digest_size int, same_digest bool) bool
	ensures
		result == (!stale && digest_size == 71 && same_digest)
{
	return !stale && digest_size == 71 && same_digest
}

// SQL orders exact IDs first and returns at most two rows. Repeated hash
// prefixes are ambiguous unless the first row is the exact ID.
pub fn index_lookup(rows int, exact bool) (found bool, ambiguous bool)
	ensures
		found == (rows == 1 || (rows == 2 && exact))
		ambiguous == (rows == 2 && !exact)
		!found || !ambiguous
		rows != 0 || (!found && !ambiguous)
{
	if rows == 2 {
		return exact, !exact
	}
	return rows == 1, false
}

// -1 rejects an invalid request or an overfull result set. A hash hit
// ends the search even when more results would fit in the page.
pub fn index_remaining(limit int, hits int, by_hash bool) int
	ensures
		(result == -1) == (limit < 1 || limit > 100 || hits < 0 || hits > limit)
		result >= -1 && result <= 100
		result < 0 || (hits + result <= limit)
		result < 0 || !by_hash || hits == 0 || result == 0
		result < 0 || (by_hash && hits > 0) || hits + result == limit
{
	if limit < 1 || limit > 100 || hits < 0 || hits > limit {
		return -1
	}
	if by_hash && hits > 0 {
		return 0
	}
	return limit - hits
}
