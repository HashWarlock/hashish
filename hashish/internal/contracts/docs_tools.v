module contracts

// The caller's operation selects which arguments are legal. Zero denotes
// an omitted positive page or part. No document may be fetched on denial.
pub fn docs_read_mode(outline bool, section bool, part int, page int, whole bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (outline && !section && part == 0 && page >= 0)
		(result == 1) == (!outline && page == 0 && part >= 0 && (section || whole))
		whole || section || result != 1
{
	if outline { return if !section && part == 0 && page >= 0 { 2 } else { 0 } }
	if page != 0 || part < 0 || (!section && !whole) { return 0 }
	return 1
}

// A change in either the source snapshot or the invitation to use this
// tool invalidates the whole answer. Outlines never include file paths.
pub fn docs_release(worker bool, allowed bool, same bool, active bool, work bool, paths bool, outline bool) bool
	ensures
		result == (worker && allowed && same && active && (!paths || (work && !outline)))
		!result || (worker && allowed && same && active)
		!result || !paths || (work && !outline)
{
	if !worker || !allowed || !same || !active { return false }
	return !paths || (work && !outline)
}

// Decide the page break without adding two untrusted lengths first.
pub fn docs_page_break(occupied int, next int, first bool) bool
	ensures
		result == (!first && occupied >= 0 && occupied <= 30000 && next > 30000 - occupied)
		!result || !first
{
	if first || occupied < 0 || occupied > 30000 { return false }
	return next > 30000 - occupied
}
