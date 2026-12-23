module main

// A single synchronous operation receives up to 48 rows with an opaque
// tile index, size (1 small, 2 wide, 3 large), visibility, path length
// (-1 for a grid) and at most 48 ASCII path characters. Rows 48..142 are
// scratch tree nodes. Row 143 holds a divider prefix, 144..191 the result.
// Only these signed integers cross the boundary. No strings, callbacks to
// the network, heap pointers or exported V aggregate layouts are needed.
@[wasm_import_namespace: 'canvas']
fn WASM.get(row int, column int) int

@[wasm_import_namespace: 'canvas']
fn WASM.set(row int, column int, value int)

fn prefix(row int, length int, target int) bool {
	if WASM.get(row, 3) < length { return false }
	for i := 0; i < length; i++ {
		if WASM.get(row, i + 4) != WASM.get(target, i + 4) { return false }
	}
	return true
}

fn copy_path(src int, dest int, length int) {
	WASM.set(dest, 3, length)
	for i := 0; i < length; i++ {
		WASM.set(dest, i + 4, WASM.get(src, i + 4))
	}
}

fn set_percent(row int, offset int, percent int) {
	WASM.set(row, offset + 5, 48 + percent / 10)
	WASM.set(row, offset + 6, 48 + percent % 10)
}

fn branch(row int, length int, axis int, percent int, side int) {
	WASM.set(row, length + 4, axis)
	set_percent(row, length, percent)
	WASM.set(row, length + 7, side)
	WASM.set(row, 3, length + 4)
}

// Split a list recursively at the ceiling of its midpoint. Use integer
// arithmetic to round each split to the nearest multiple of five.
fn divide(row int, ordinal int, count int, axis int) {
	mut at := ordinal
	mut total := count
	for total > 1 {
		half := (total + 1) / 2
		ratio := 5 * ((40 * half + total) / (2 * total))
		mut side := 97
		if at >= half {
			at -= half
			total -= half
			side = 98
		} else {
			total = half
		}
		branch(row, WASM.get(row, 3), axis, ratio, side)
	}
}

// Convert the four-unit grid to a split tree, preserving reading order.
// A single row of multiple tiles becomes two rows around the chat bar.
fn arrange(count int) {
	mut groups := 0
	mut width := 0
	for i := 0; i < count; i++ {
		mut units := 2
		if WASM.get(i, 1) == 1 { units = 1 }
		if width == 0 || width + units > 4 {
			WASM.set(48 + groups, 0, i)
			groups++
			width = 0
		}
		width += units
	}
	if groups == 1 && count > 1 {
		WASM.set(49, 0, (count + 1) / 2)
		groups = 2
	}
	WASM.set(48 + groups, 0, count)
	for group := 0; group < groups; group++ {
		start := WASM.get(48 + group, 0)
		end := WASM.get(49 + group, 0)
		for i := start; i < end; i++ {
			WASM.set(i, 3, 0)
			divide(i, group, groups, 121)
			divide(i, i - start, end - start, 120)
		}
	}
}

fn clear_node(slot int) {
	for j := 0; j < 5; j++ { WASM.set(slot, j, 0) }
}

// A node holds an axis and percentage, links to both children and a
// one-based leaf number. A complete tree of n leaves has 2n-1 nodes.
fn build_tree(count int) bool {
	mut last := 48
	clear_node(last)
	for i := 0; i < count; i++ {
		length := WASM.get(i, 3)
		if length < 0 || length > 48 || length % 4 != 0 { return false }
		mut pos := 48
		for j := 0; j < length; j += 4 {
			if WASM.get(pos, 4) != 0 { return false }
			axis := WASM.get(i, j + 4)
			tens := WASM.get(i, j + 5) - 48
			ones := WASM.get(i, j + 6) - 48
			side := WASM.get(i, j + 7) - 97
			ratio := tens * 10 + ones
			if (axis != 120 && axis != 121) || side < 0 || side > 1
				|| tens < 1 || tens > 9 || (ones != 0 && ones != 5) || ratio > 90 {
				return false
			}
			if WASM.get(pos, 0) == 0 {
				WASM.set(pos, 0, axis)
				WASM.set(pos, 1, ratio)
			} else if WASM.get(pos, 0) != axis || WASM.get(pos, 1) != ratio {
				return false
			}
			if WASM.get(pos, 2 + side) == 0 {
				last++
				if last > 142 { return false }
				clear_node(last)
				WASM.set(pos, 2 + side, last)
			}
			pos = WASM.get(pos, 2 + side)
		}
		if WASM.get(pos, 4) != 0 || WASM.get(pos, 0) != 0 { return false }
		WASM.set(pos, 4, i + 1)
	}
	return last == 46 + 2 * count
}

// Mark surviving subtrees bottom up, then emit leaves in display order.
// An empty sibling collapses one divider without changing deeper ratios.
fn retained(slot int) bool {
	leaf := WASM.get(slot, 4)
	if leaf > 0 { return WASM.get(leaf - 1, 2) != 0 }
	a := WASM.get(slot, 2)
	b := WASM.get(slot, 3)
	left := retained(a)
	right := retained(b)
	if !left { WASM.set(slot, 2, 0) }
	if !right { WASM.set(slot, 3, 0) }
	return left || right
}

fn project(slot int, dest int, depth int) int {
	leaf := WASM.get(slot, 4)
	if leaf > 0 {
		WASM.set(dest, 0, leaf - 1)
		copy_path(143, dest, depth)
		return dest + 1
	}
	a := WASM.get(slot, 2)
	b := WASM.get(slot, 3)
	if a == 0 { return project(b, dest, depth) }
	if b == 0 { return project(a, dest, depth) }
	axis := WASM.get(slot, 0)
	ratio := WASM.get(slot, 1)
	branch(143, depth, axis, ratio, 97)
	next := project(a, dest, depth + 4)
	branch(143, depth, axis, ratio, 98)
	return project(b, next, depth + 4)
}

// Operation codes: 0 validate, 1 grid to panes, 2 keep visible, 3 split,
// 4 balance, 5 set a divider, 6 move, 7 keyboard resize, 8 panes to grid.
// Negative results reject a proposal. The caller keeps its previous state.
pub fn pane_layout(count int, operation int, selected int, target int, argument int) int {
	if count < 1 || count > 48 || operation < 0 || operation > 8 { return -1 }
	mut grid := WASM.get(0, 3) == -1
	for i := 0; i < count; i++ {
		if (WASM.get(i, 3) == -1) != grid { return -1 }
	}
	if grid && (operation == 1 || operation == 3) {
		arrange(count)
		grid = false
	}
	if !grid && !build_tree(count) { return -1 }
	if operation == 0 { return count }
	if operation == 2 || operation == 3 {
		if grid {
			mut kept := 0
			for i := 0; i < count; i++ {
				if WASM.get(i, 2) == 0 { continue }
				WASM.set(144 + kept, 0, i)
				WASM.set(144 + kept, 3, -1)
				kept++
			}
			return kept
		}
		if operation == 3 {
			if selected < 0 || selected >= count || target < 0 || target > count
				|| selected == target || (argument != 1 && argument != 2) { return -1 }
			if target == count && count >= 48 { return -2 }
			for i := 0; i < count; i++ {
				if i == target { WASM.set(i, 2, 0) } else { WASM.set(i, 2, 1) }
			}
		}
		if !retained(48) { return 0 }
		end := project(48, 144, 0)
		if operation == 2 { return end - 144 }
		mut pos := end - 1
		for pos >= 144 && WASM.get(pos, 0) != selected {
			WASM.set(pos + 1, 0, WASM.get(pos, 0))
			copy_path(pos, pos + 1, WASM.get(pos, 3))
			pos--
		}
		if pos < 144 { return -1 }
		length := WASM.get(pos, 3)
		if length >= 48 { return -3 }
		WASM.set(pos + 1, 0, target)
		copy_path(pos, pos + 1, length)
		branch(pos, length, 119 + argument, 50, 97)
		branch(pos + 1, length, 119 + argument, 50, 98)
		return end - 143
	}
	if operation == 6 && (selected < 0 || target < 0 || selected >= count || target >= count) {
		return -1
	}
	mut depth := WASM.get(143, 3)
	mut ratio := argument
	if operation == 7 {
		if grid || selected < 0 || selected >= count || target < 1 || target > 4 { return -1 }
		axis := 120 + (target - 1) / 2
		depth = WASM.get(selected, 3) - 4
		for depth >= 0 && WASM.get(selected, depth + 4) != axis { depth -= 4 }
		if depth < 0 { return -4 }
		copy_path(selected, 143, depth)
		current := 10 * (WASM.get(selected, depth + 5) - 48) + WASM.get(selected, depth + 6) - 48
		ratio = divider_key(axis - 119, target, argument == 10, current)
		if ratio == current { return -5 }
	}
	if operation == 5 || operation == 7 {
		if grid || depth < 0 || depth > 44 || depth % 4 != 0 { return -1 }
		ratio = clamp_ratio(f64(ratio))
	}
	for i := 0; i < count; i++ {
		mut src := i
		if operation == 6 {
			if i == target {
				src = selected
			} else if !grid && i == selected {
				src = target
			} else if grid && selected <= i && i < target {
				src++
			} else if grid && target < i && i <= selected {
				src--
			}
		}
		dest := 144 + i
		WASM.set(dest, 0, src)
		mut length := WASM.get(i, 3)
		if operation == 8 { length = -1 }
		copy_path(i, dest, length)
		if operation == 4 {
			for j := 0; j < length; j += 4 { set_percent(dest, j, 50) }
		} else if (operation == 5 || operation == 7) && length > depth && prefix(i, depth, 143) {
			set_percent(dest, depth, ratio)
		}
	}
	return count
}
