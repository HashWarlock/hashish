module contracts

// A live grant always takes precedence over a remembered mode.
// 0 unavailable, 1 read, 2 read with Edit, 3 editing with Done.
pub fn document_mode(person bool, read bool, write bool, same_epoch bool, editing bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!person || !read)
		(result == 1) == (person && read && (!write || !same_epoch))
		(result == 2) == (person && read && write && same_epoch && !editing)
		(result == 3) == (person && read && write && same_epoch && editing)
{
	if !person || !read { return 0 }
	if !write || !same_epoch { return 1 }
	if editing { return 3 }
	return 2
}

// A stale or in-flight edit must never be acknowledged as saved.
// An explicit mode change is conditional on the revision the person saw.
pub fn document_mode_change(mode int, expected int, current int, editing bool) bool
	ensures
		result == (expected > 0 && expected == current
			&& ((mode == 2 && editing) || (mode == 3 && !editing)))
		!result || (mode >= 2 && mode <= 3 && expected == current)
{
	if expected <= 0 || expected != current { return false }
	if editing { return mode == 2 }
	return mode == 3
}

// Prefer the unchanged occurrence. If it is gone, try its heading.
// With neither match, keep the scroller's existing pixel position.
pub fn document_restore(changed bool, block bool, heading bool) int
	ensures
		(result == 1) == (changed && block)
		(result == 2) == (changed && !block && heading)
		(result == 0) == (!changed || (!block && !heading))
		result >= 0 && result <= 2
{
	if !changed { return 0 }
	if block { return 1 }
	if heading { return 2 }
	return 0
}

// Never allow a renderer to turn pathological input into an unbounded
// number of DOM nodes. Over budget, show the entire source as text.
pub fn document_layout(bytes int, lines int, nodes int) bool
	ensures
		result == (bytes >= 0 && bytes <= 1048576 && lines >= 0 && lines <= 16384
			&& nodes >= 0 && nodes <= 32768)
{
	return bytes >= 0 && bytes <= 1048576 && lines >= 0 && lines <= 16384
		&& nodes >= 0 && nodes <= 32768
}
