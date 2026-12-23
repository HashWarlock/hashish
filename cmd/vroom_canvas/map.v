module main

// Products are sorted by stable ID before placement. Axis 1 selects x,
// axis 2 selects y. Preserve the staggered layout for three products.
pub fn map_initial(index int, count int, axis int) int {
	if count <= 0 || index < 0 || index >= count { return 0 }
	if count == 3 {
		if axis == 2 { return index * 160 }
		if index == 1 { return 420 }
		if index == 2 { return 36 }
		return 0
	}
	mut columns := 1
	// The first integer whose square covers the count, without overflow.
	for columns < 1 + (count - 1) / columns {
		columns++
	}
	if axis == 1 { return (index % columns) * 400 }
	return (index / columns) * 280
}

// Match the persisted canvas limits. Ties round toward positive infinity
// on either side of zero, including when moving left or up.
pub fn map_bound(value f64) int {
	if value != value { return 0 }
	if value <= -100000.0 { return -100000 }
	if value >= 100000.0 { return 100000 }
	whole := int(value)
	fraction := value - f64(whole)
	if fraction >= 0.5 { return whole + 1 }
	if fraction < -0.5 { return whole - 1 }
	return whole
}

pub fn map_world(local f64, origin f64, scale f64) f64 {
	return (local - origin) / scale
}

pub fn map_origin(local f64, world f64, scale f64) f64 {
	return local - world * scale
}

pub fn map_scale(amount f64) f64 {
	if amount < 0.1 { return 0.1 }
	if amount > 2.0 { return 2.0 }
	return amount
}

// Fit may go below the manual zoom limit to show widely separated cards.
pub fn map_fit(width f64, height f64, scene_width f64, scene_height f64) f64 {
	if scene_width <= 0.0 || scene_height <= 0.0 { return 1.0 }
	mut available := width - 44.0
	if width > 700.0 { available = width - 124.0 }
	if available < 100.0 { available = 100.0 }
	mut vertical := height - 184.0
	if vertical < 100.0 { vertical = 100.0 }
	mut scale := available / scene_width
	if vertical / scene_height < scale { scale = vertical / scene_height }
	if scale > 1.0 { return 1.0 }
	return scale
}

// Prefer the outer horizontal margin if both sides have room. Center
// vertically. In either dimension protect a ten pixel viewport inset.
pub fn map_panel(axis int, start f64, end f64, viewport f64, size f64) f64 {
	mut point := start + (end - start - size) / 2.0
	if axis == 1 {
		space := viewport - end
		mut after := start < space
		if start >= size + 33.0 && space >= size + 33.0 { after = start > space }
		point = start - 23.0 - size
		if after { point = end + 23.0 }
	}
	if point > viewport - size - 10.0 { point = viewport - size - 10.0 }
	if point < 10.0 { return 10.0 }
	return point
}

fn map_abs(value f64) f64 {
	if value < 0.0 { return -value }
	return value
}

// Facing ports use the same left, right, up, down order as keyboard input.
pub fn map_side(dx f64, dy f64) int {
	if map_abs(dx) > map_abs(dy) * 1.25 {
		if dx > 0.0 { return 2 }
		return 1
	}
	if dy > 0.0 { return 4 }
	return 3
}

pub fn map_reach(dx f64, dy f64, width f64, height f64) f64 {
	mut gap := map_abs(dy) - height
	if map_side(dx, dy) <= 2 { gap = map_abs(dx) - width }
	reach := gap * 0.52
	if reach < 44.0 { return 44.0 }
	if reach > 260.0 { return 260.0 }
	return reach
}

// Tools are select, pan, connect and comment. Return a gesture code for
// drop, pan, link, move or inspect. Zero ignores the pointer.
pub fn map_gesture(tool int, editable bool, source bool, tray bool, viewport bool, card bool,
	port bool, body bool, control bool) int {
	if tray && editable { return 1 }
	if viewport && (tool == 2 || (!card && !control)) { return 2 }
	if port || (body && tool == 3) { return 3 }
	if body && tool == 1 && !source {
		if editable { return 4 }
		return 5
	}
	return 0
}

pub fn map_drag(original f64, offset f64, scale f64, pointer f64, half f64, drop bool) int {
	if drop { return map_bound(pointer - half) }
	return map_bound(original + offset / scale)
}

pub fn map_nudge(position f64, key int, axis int, shift bool) int {
	mut step := 10.0
	if shift { step = 50.0 }
	if key == axis * 2 - 1 { return map_bound(position - step) }
	if key == axis * 2 { return map_bound(position + step) }
	return map_bound(position)
}
