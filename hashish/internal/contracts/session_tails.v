module contracts

// 0 is a cold, read-only or closed session. -1 invalidates the entire
// cache. A sparse import can be visible to an already cached descendant.
pub fn tail_update(warm bool, accepted bool, fence i64, entry i64, well_formed bool) int
	ensures
		(result == 0) == (!warm || !accepted)
		(result == 1) == (warm && accepted && well_formed && fence >= 0 && entry > fence)
		(result == -1) == (warm && accepted && (!well_formed || fence < 0 || entry <= fence))
{
	if !warm || !accepted { return 0 }
	if !well_formed || fence < 0 || entry <= fence { return -1 }
	return 1
}

// An empty marker answers every earlier cutoff. An older lookup must not
// replace the newest known marker. A missing cutoff is represented by -1.
pub fn tail_marker_hit(marker i64, cutoff i64) bool
	ensures
		result == (marker >= 0 && (cutoff == -1 || (cutoff >= 0 && marker <= cutoff)))
{
	if marker < 0 { return false }
	return cutoff == -1 || (cutoff >= 0 && marker <= cutoff)
}

pub fn tail_marker_keep(latest i64, cutoff i64) bool
	ensures
		result == (cutoff == -1 || (latest >= 0 && latest <= cutoff))
{
	if cutoff == -1 { return true }
	if latest < 0 { return false }
	return latest <= cutoff
}

// Zero means no entries. -1 denies an invalid or invisible requested
// position. Historical reads must never silently fall back to the latest.
pub fn context_tail(current bool, latest i64, requested i64, visible bool) i64
	ensures
		!current || latest < 0 || result == latest
		current || (visible && requested > 0) || result == -1
		current || !visible || requested <= 0 || result == requested
		result == 0 || result == -1 || result > 0
{
	if current {
		if latest < 0 { return -1 }
		return latest
	}
	if !visible || requested <= 0 { return -1 }
	return requested
}
