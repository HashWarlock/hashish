module contracts

// A view is issued by a trusted product host. The viewer grant is
// independent of both the deployment owner and the per-script grant.
pub fn product_page_person(valid bool, same_product bool, issued i64, live i64) bool
	ensures
		result == (valid && same_product && issued > 0 && issued == live)
{
	return valid && same_product && issued > 0 && issued == live
}

// The launcher selects the root, the product and the authenticated
// principal. Neither a map-only grant nor a Vroom read alone suffices.
pub fn product_page_access(bound bool, person bool, view bool, read bool) bool
	ensures
		result == (bound && person && view && read)
{
	return bound && person && view && read
}

// 0 refuses the mount. A change to either grant invalidates a component.
pub fn product_page_script(open bool, person bool, epoch i64) i64
	ensures
		result >= 0
		(result > 0) == (open && person && epoch > 0)
		result == 0 || result == epoch
{
	if !open || !person || epoch <= 0 { return 0 }
	return epoch
}

// A client never sees a mixture of web publications. Reapplying the
// same bytes is still a new sequence, even if nothing was reloaded.
pub fn product_page_release(person bool, granted bool, serving bool, stage int, before int, after int) bool
	ensures
		result == (person && granted && serving && stage == 0 && before >= 0 && before == after)
		!result || (before == after && after >= 0)
{
	if !person || !granted || !serving || stage != 0 { return false }
	return before >= 0 && before == after
}

// Idle and busy mounts have different cleanup owners. The last active
// renderer handles a close that occurred in a callback.
pub fn product_page_dispose(closed bool, busy bool, finishing bool) bool
	ensures
		result == ((!finishing && !closed && !busy) || (finishing && closed && busy))
{
	if finishing { return closed && busy }
	return !closed && !busy
}

pub fn product_page_context(viewer bool, context bool, active bool, selected bool, available bool) bool
	ensures
		result == (viewer && context && active && selected && available)
{
	return viewer && context && active && selected && available
}

// The map carries counts for active rooms only. Reject malformed counts
// and never let a portfolio total exceed the exact JSON integer range.
pub fn product_page_count(used i64, count i64) i64
	ensures
		result == -1 || (result >= used && result >= count && result <= 9007199254740991)
		(result >= 0) == (used >= 0 && used <= 9007199254740991 && count >= 0 && count <= 2147483647 && used <= 9007199254740991 - count)
		result < 0 || result == used + count
{
	if used < 0 || count < 0 || count > 2147483647 || used > 9007199254740991 - count { return -1 }
	return used + count
}

// Each rendered text frame is bounded separately from the host's
// complete web inventory. A refused frame is never partially exposed.
pub fn product_page_space(parts int, used int, bytes int) bool
	ensures
		result == (parts >= 0 && parts < 32 && used >= 0 && used <= 65536 && bytes >= 0 && bytes <= 65536 - used)
		!result || (used + bytes <= 65536 && parts + 1 <= 32)
{
	if parts < 0 || parts >= 32 || used < 0 || used > 65536 || bytes < 0 { return false }
	return bytes <= 65536 - used
}
