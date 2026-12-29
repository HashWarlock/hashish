module contracts

// A commit records function components once on mount or when the renderer
// reports work. The component itself may render but reuse all its children.
pub fn render_count(visible bool, component bool, previous bool, worked bool) bool
	ensures
		result == (visible && component && (!previous || worked))
		!result || (visible && component)
		!result || !previous || worked
{
	return visible && component && (!previous || worked)
}

pub fn render_walk(visible bool, previous bool, reused bool) bool
	ensures
		result == (visible && !(previous && reused))
		!visible || previous || result
		!result || visible
{
	return visible && (!previous || !reused)
}

// A memo component passes on its own effective key, even when absent.
pub fn render_inherit(root bool, parent_memo bool) bool
	ensures
		result == (!root && parent_memo)
{
	return !root && parent_memo
}

pub fn render_depth(first bool, depth int, prior int) bool
	ensures
		result == ((first && depth == 0) || (!first && depth >= 1 && depth <= 128
			&& prior >= 0 && prior <= 128 && depth <= prior + 1))
		!result || (depth >= 0 && depth <= 128)
		!result || (first == (depth == 0))
		!result || first || (prior >= 0 && prior <= 128 && depth <= prior + 1)
{
	if first { return depth == 0 }
	return depth > 0 && depth <= 128 && prior >= 0 && prior <= 128 && depth <= prior + 1
}

// Each diagnostic and render has an independent budget. A failed reply
// cannot partially add entries to a page or consume earlier entries.
pub fn render_fit(held int, incoming int, diagnostics int) bool
	ensures
		!result || (held >= 0 && incoming >= 0 && held <= 4096 && incoming <= 4096)
		!result || (diagnostics >= 0 && diagnostics <= 64)
		!result || held + incoming <= 4096
{
	return held >= 0 && held <= 4096 && incoming >= 0 && incoming <= 4096 - held
		&& diagnostics >= 0 && diagnostics <= 64
}

pub fn render_read(active bool, closed bool, allowed bool, valid bool) bool
	ensures
		result == (active && !closed && allowed && valid)
		!result || (active && allowed && !closed)
{
	return active && !closed && allowed && valid
}
