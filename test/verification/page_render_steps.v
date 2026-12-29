module contracts

fn render_reused_descendant(previous bool, worked bool, reused bool) bool
	ensures
		!result
{
	child := render_walk(true, true, true)
	grandchild := render_walk(child, previous, reused)
	return render_count(grandchild, true, previous, worked)
}

fn render_component_with_reused_children() bool
	ensures
		result
{
	return render_count(true, true, true, true) && !render_walk(true, true, true)
}

fn render_double_memo(root bool) bool
	ensures
		result
{
	return !render_inherit(true, root) && render_inherit(false, true)
		&& render_inherit(false, true) && !render_inherit(false, false)
}

fn render_first_child(depth int) bool
	ensures
		result == (depth == 1)
{
	return render_depth(true, 0, -1) && render_depth(false, depth, 0)
}

fn render_no_overflow(held int, added int, diagnostics int) int
	ensures
		result >= 0 && result <= 4096
{
	if !render_fit(held, added, diagnostics) { return 0 }
	return held + added
}

fn render_no_read_after_revoke(active bool, closed bool, valid bool) bool
	ensures
		!result
{
	allowed := render_read(active, closed, true, valid)
	return allowed && render_read(active, closed, false, valid)
}
