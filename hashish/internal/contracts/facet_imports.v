module contracts

// A fixture may name modules under a host-owned namespace. It cannot
// elect that namespace itself or reuse the checkout or an SDK prefix.
pub fn fixture_import_root(valid bool, reserved bool, overlaps bool, count int) bool
	ensures
		result == (valid && !reserved && !overlaps && count >= 0 && count < 64)
		!result || (!reserved && !overlaps)
		count < 64 || !result
{
	return valid && !reserved && !overlaps && count >= 0 && count < 64
}

// -1 refuses the checkout, 0 leaves the queue unchanged, 1 adds a module.
// Never resolve ambient imports on the host filesystem. Validate spelling
// before deduplication, including at the queue limit.
pub fn fixture_import_edge(scoped bool, exact bool, safe bool, seen bool, count int) int
	ensures
		result >= -1 && result <= 1
		!scoped || (exact && safe) || result == -1
		scoped || result == 0
		(result == 1) == (scoped && exact && safe && !seen && count >= 0 && count < 64)
		!scoped || !exact || !safe || !seen || result == 0
		result != 1 || count + 1 <= 64
{
	if !scoped { return 0 }
	if !exact || !safe { return -1 }
	if seen { return 0 }
	if count < 0 || count >= 64 { return -1 }
	return 1
}

// Discovery can retain a named row for an unavailable module. Neither a
// callback nor the compiler may consume it, even with a stale approval.
pub fn fixture_import_ready(known bool, missing bool) bool
	ensures
		result == (known && !missing)
		!missing || !result
{
	return known && !missing
}
// An overlapping namespace is allowed only for the contracts a host
// explicitly selects on a known built-in. The fixed SDK is always reserved.
pub fn fixture_import_reserved(sdk bool, overlaps bool, builtins bool, owner bool,
	contracts_dir bool) bool
	ensures
		result == (sdk || (overlaps && !(builtins && owner && contracts_dir)))
		!sdk || result
		result || !overlaps || (builtins && owner && contracts_dir)
{
	if sdk { return true }
	return overlaps && (!builtins || !owner || !contracts_dir)
}

// Two inventories are compared at the same folder and kind, never by
// manifest display name. Keep the old name visible after a removal.
pub fn fixture_facet_dirty(before bool, after bool, equal bool, missing bool) bool
	ensures
		result == (before != after || (after && (!equal || missing)))
		before == after || result
		!after || !missing || result
		!before || !after || result || equal
{
	if before != after { return true }
	return after && (!equal || missing)
}
