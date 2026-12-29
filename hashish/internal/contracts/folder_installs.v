module contracts

// npm 6 and other managers can leave no package table. A present but
// unreadable file, or a malformed table, is never evidence of an install.
pub fn install_lock(present bool, parsed bool, table bool, object bool, matches bool) bool
	ensures
		result == (!present || (parsed && (!table || (object && matches))))
		!present || !result || parsed
		!present || !table || !result || (object && matches)
{
	if !present { return true }
	if !parsed { return false }
	return !table || (object && matches)
}

// Absence is a first observation too. Compare only the current external
// list against the original observation for the same package directory.
pub fn install_changed(external bool, seen bool, loaded bool, installed bool, equal bool) bool
	ensures
		result == (external && seen && (loaded != installed || (loaded && !equal)))
		!result || (seen && external)
		loaded || installed || !result
{
	if !external || !seen { return false }
	if loaded != installed { return true }
	return loaded && !equal
}

// Fold every sharer, including excluded plugins, into one verdict per
// install root. A later match cannot clear an earlier refusal.
pub fn install_evidence(prior bool, manifest bool, ranges bool) bool
	ensures
		result == (prior && manifest && ranges)
		!result || prior
{
	return prior && manifest && ranges
}

// 0 unchanged, 1 wait for Apply, 2 restart, 3 prepare this group.
// Targeted operations only observe the last full Apply's restart mark.
pub fn install_action(asked bool, full bool, locked bool, changed bool, latched bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !asked
		(result == 3) == (asked && full && locked && !changed)
		(result == 2) == (asked && ((!full && latched) || (full && locked && changed)))
		full || result != 3
		!asked || !full || locked || result == 1
{
	if !asked { return 0 }
	if !full {
		if latched { return 2 }
		return 1
	}
	if !locked { return 1 }
	if changed { return 2 }
	return 3
}

pub fn install_target(known bool, same_catalog bool, allowed bool, extra int) bool
	ensures
		result == (known && same_catalog && allowed && extra == 0)
		!result || (known && same_catalog)
		!result || (allowed && extra == 0)
{
	return known && same_catalog && allowed && extra == 0
}

// A missing import is reportable even before the first worker connects.
// Code 1 is a general preparation failure. Code 2 is a worker failure.
pub fn install_failure(prepared bool, worker bool) int
	ensures
		(result == 0) == prepared
		(result == 1) == (!prepared && !worker)
		(result == 2) == (!prepared && worker)
		result >= 0 && result <= 2
{
	if prepared { return 0 }
	if worker { return 2 }
	return 1
}

pub fn install_commit(action int, count int, prepared int) bool
	ensures
		result == (action == 3 && count > 0 && count <= 128 && prepared == count)
		!result || (action == 3 && prepared > 0)
		count == prepared || !result
{
	if action != 3 || count < 1 || count > 128 { return false }
	return prepared == count
}

// The host prepares immutable references. Neither they nor a switch nor
// a first observation are published until the final read and grant agree.
pub fn install_publish(start bool, finish bool, stable bool) bool
	ensures
		result == (start && finish && stable)
		!result || (start && finish)
		stable || !result
{
	return start && finish && stable
}
