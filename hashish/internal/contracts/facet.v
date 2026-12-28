module contracts

// Only the build host may issue approvals. A complete, bounded set is
// published atomically, never a partial match with an old generation.
pub fn facet_set(approvals int, sources int) bool
	ensures
		result == (approvals >= 0 && approvals <= 64 && sources == approvals)
{
	return approvals == sources && sources >= 0 && sources <= 64
}

pub fn facet_pin(name bool, digest bool, duplicate bool) bool
	ensures
		result == (name && digest && !duplicate)
{
	return !duplicate && name && digest
}

// Size is the source length in bytes before wrapping. Every source must
// consume exactly one approval and match the digest of its own bytes.
pub fn facet_source(known bool, repeat bool, same bool, text bool, size int) bool
	ensures
		result == (known && !repeat && same && text && size > 0 && size <= 1048576)
		same || !result
{
	if !known || repeat || !same { return false }
	return text && size >= 1 && size <= 1048576
}

// The router does an exact match against the generated URL table.
// It never resolves a client path on disk.
pub fn facet_route(host bool, get bool, published bool) bool
	ensures
		result == (host && get && published)
		!result || host
{
	return published && host && get
}

// Only product IDs are passed to the client slot. Neither this decision
// nor a browser facet gives a new read or write capability.
pub fn facet_components(principal bool, same bool, view bool, available bool) bool
	ensures
		result == (principal && same && view && available)
		!result || (same && view)
{
	if !principal || !same { return false }
	return view && available
}
