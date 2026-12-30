module contracts

// The public refusal is scoped to the requested, installed kind. Only a
// minimum-role refusal may disclose which rank the declaration requires.
// Codes 12..15 represent Viewer through Admin. Code 5 is unavailable.
pub fn making_reason(code int, required int, same_target bool) int
	ensures
		result >= 0 && result <= 15
		(result == 0) == (same_target && code == 0)
		result < 12 || (same_target && code == 10 && required >= 1 && required <= 4 && result == 11 + required)
		!same_target || code != 10 || required < 1 || required > 4 || result == 11 + required
		same_target || result == 5
		!same_target || code < 1 || code > 9 || result == code
		!same_target || code != 11 || result == 11
{
	if !same_target || code < 0 || code > 11 { return 5 }
	if code != 10 { return code }
	if required < 1 || required > 4 { return 5 }
	return 11 + required
}

// Check the proposed destination, including the moment a new workspace
// and its parts are assembled. A fixed item can only be removed with its
// parent. A move cannot silently discard a managed group's grant.
pub fn making_location(fixed bool, below_only bool, holds bool, duplicate bool, outside bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!fixed && (!below_only || holds) && !duplicate && !outside)
		(result == 1) == fixed
		(result == 2) == (!fixed && below_only && !holds)
		(result == 3) == (!fixed && (!below_only || holds) && duplicate)
		(result == 4) == (!fixed && (!below_only || holds) && !duplicate && outside)
{
	if fixed { return 1 }
	if below_only && !holds { return 2 }
	if duplicate { return 3 }
	if outside { return 4 }
	return 0
}

// A fixed flag needs either a trusted fixed seed in the root or a
// registered part of a composite workspace. These origins are disjoint.
pub fn making_fixed(fixed bool, seed bool, registered bool, part bool, root bool) bool
	ensures
		result == ((!seed && (!fixed || (registered && part && !root))) || (seed && root && !registered && !part && fixed))
		!result || !fixed || seed || (part && registered)
		!result || !seed || (fixed && root && !registered)
{
	if seed { return root && !registered && !part && fixed }
	return !fixed || (registered && part && !root)
}

// Hiding one incoming override quiets only its own inherited kind.
// An explicit show is effective only for rows that reach this level.
pub fn making_inherit(arrives bool, quiet bool, single bool, suppressed bool, switched bool, shown bool) bool
	ensures
		result == (arrives && ((switched && shown) || (!switched && !quiet && (!single || !suppressed))))
		!result || arrives
		!result || !quiet || (switched && shown)
		!result || !single || !suppressed || (switched && shown)
{
	if !arrives { return false }
	if switched { return shown }
	return !quiet && (!single || !suppressed)
}

// A row outside the session requires privacy. Removing the last outside
// row does not reopen anything. Only an explicit open may do that.
pub fn making_privacy(closed bool, outside bool, open_requested bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (outside && open_requested)
		(result == 1) == (!open_requested && (closed || outside))
		(result == 2) == (!outside && (!closed || open_requested))
{
	if open_requested && outside { return 0 }
	if !open_requested && (closed || outside) { return 1 }
	return 2
}

// The workspace type and the committed instance can independently rule
// out children. A missing registration cannot lift a recorded leaf.
pub fn making_container(known bool, type_holds bool, leaf bool) bool
	ensures
		result == (known && type_holds && !leaf)
{
	return known && type_holds && !leaf
}
