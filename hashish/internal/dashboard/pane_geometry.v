module dashboard

import math

struct PaneBox {
	group  string
	x      f64
	y      f64
	width  f64
	height f64
}

const contact_epsilon = 1e-9

fn (n PaneNode) boxes(rect PaneBox) []PaneBox {
	if n.axis == '' { return [PaneBox{ ...rect, group: n.group }] }
	row := n.axis == 'row'
	mut offset := if row { rect.x } else { rect.y }
	mut boxes := []PaneBox{}
	for i, child in n.children {
		span := n.sizes[i] * if row { rect.width } else { rect.height }
		part := if row {
			PaneBox{ ...rect, x: offset, width: span }
		} else {
			PaneBox{ ...rect, y: offset, height: span }
		}
		boxes << child.boxes(part)
		offset += span
	}
	return boxes
}

fn (a PaneBox) touching(b PaneBox, dir string) f64 {
	gap := match dir {
		'left' { b.x + b.width - a.x }
		'right' { a.x + a.width - b.x }
		'up' { b.y + b.height - a.y }
		'down' { a.y + a.height - b.y }
		else { return 0.0 }
	}
	if math.abs(gap) > contact_epsilon { return 0.0 }
	if dir in ['left', 'right'] {
		return math.min(a.y + a.height, b.y + b.height) - math.max(a.y, b.y)
	}
	return math.min(a.x + a.width, b.x + b.width) - math.max(a.x, b.x)
}

// Choose the longest shared edge. Equal lengths keep the first group in
// visual order. A diagonal corner does not establish contact.
fn (n PaneNode) neighbour(pane string, dir string) ?PaneNode {
	from := n.containing(pane)?
	boxes := n.boxes(PaneBox{ width: 1, height: 1 })
	mut start := PaneBox{}
	for rect in boxes {
		if rect.group == from.group { start = rect }
	}
	mut best := ''
	mut longest := 0.0
	for rect in boxes {
		if rect.group == from.group { continue }
		shared := start.touching(rect, dir)
		if shared > longest + contact_epsilon {
			best = rect.group
			longest = shared
		}
	}
	return n.named(best)
}

fn divider_bounds(a f64, b f64) (f64, f64) {
	least := math.min(0.1, math.min(a, b))
	return least, a + b - least
}

fn resized_pair(a f64, b f64, delta f64) (f64, f64) {
	least, _ := divider_bounds(a, b)
	if delta > 0 {
		if delta >= b - least { return a + (b - least), least }
	} else if -delta >= a - least {
		return least, b + (a - least)
	}
	return a + delta, b - delta
}

fn (n PaneNode) resize(axis string, first string, second string, share f64) PaneNode {
	if n.axis == '' { return n }
	mut left := -1
	mut right := -1
	for i, child in n.children {
		if child.named(first) != none { left = i }
		if child.named(second) != none { right = i }
	}
	if left < 0 || right < 0 || left > right { return n }
	if left == right {
		mut kids := n.children.clone()
		kids[left] = kids[left].resize(axis, first, second, share)
		return PaneNode{ ...n, children: kids }
	}
	if n.axis != axis { return n }
	mut sizes := n.sizes.clone()
	a, b := sizes[left], sizes[right]
	before, after := resized_pair(a, b, (a + b) * share - a)
	sizes[left] = before
	sizes[right] = after
	return PaneNode{ ...n, sizes: sizes }
}
