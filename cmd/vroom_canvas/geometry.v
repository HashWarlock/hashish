module main

// Percentages are stored on a five-point grid. Compare the fractional
// part directly so a half step rounds up, including during leftward drags.
// Bound the floating value before converting it to a WebAssembly integer.
pub fn clamp_ratio(proposal f64) int {
	if proposal != proposal { return 50 }
	if proposal <= 10.0 { return 10 }
	if proposal >= 90.0 { return 90 }
	units := proposal / 5.0
	whole := int(units)
	if units - f64(whole) >= 0.5 { return 5 * (whole + 1) }
	return 5 * whole
}

// The caller removes the divider and any center chat track from the span.
// An element that lost its layout during capture keeps the current ratio.
pub fn resize_ratio(ratio int, offset f64, span f64) int {
	if !(span > 0.0) || offset != offset { return clamp_ratio(f64(ratio)) }
	return clamp_ratio(f64(ratio) + 100.0 * offset / span)
}

// Axis 1 divides columns and 2 divides rows. Keys 1..4 are left, right,
// up and down. Home, End and Enter are 5..7. Zero leaves a key unhandled.
pub fn divider_key(axis int, key int, shift bool, ratio int) int {
	if axis != 1 && axis != 2 { return 0 }
	if key == 5 { return 10 }
	if key == 6 { return 90 }
	if key == 7 { return 50 }
	if axis == 1 && key != 1 && key != 2 { return 0 }
	if axis == 2 && key != 3 && key != 4 { return 0 }
	mut step := 5.0
	if shift { step = 10.0 }
	if key == 1 || key == 3 { step = -step }
	return clamp_ratio(f64(ratio) + step)
}

// Rank neighbors by gap on the perpendicular axis, distance along the
// arrow and center alignment. Keep the one-pixel tolerance for fractional
// CSS grids. Adding one to every valid score reserves negatives for rejects.
pub fn navigation_score(direction int, left f64, top f64, width f64, height f64,
	other_left f64, other_top f64, other_width f64, other_height f64) f64 {
	if direction < 1 || direction > 4 { return -1.0 }
	mut primary := 0.0
	mut gap := 0.0
	mut offset := 0.0
	if direction <= 2 {
		if direction == 1 {
			primary = left - (other_left + other_width)
		} else {
			primary = other_left - (left + width)
		}
		gap = other_top - (top + height)
		if top - (other_top + other_height) > gap { gap = top - (other_top + other_height) }
		offset = other_top + other_height / 2.0 - top - height / 2.0
	} else {
		if direction == 3 {
			primary = top - (other_top + other_height)
		} else {
			primary = other_top - (top + height)
		}
		gap = other_left - (left + width)
		if left - (other_left + other_width) > gap { gap = left - (other_left + other_width) }
		offset = other_left + other_width / 2.0 - left - width / 2.0
	}
	if primary < -1.0 { return -1.0 }
	if gap < 0.0 { gap = 0.0 }
	if offset < 0.0 { offset = -offset }
	score := gap * 8.0 + primary + offset / 4.0
	if score != score { return -1.0 }
	return score + 1.0
}

// A split consumes its own 12px divider only along its selected axis.
// The perpendicular dimension must accommodate the larger child.
pub fn pane_minimum(axis int, dimension int, first int, second int) int {
	if axis == dimension { return first + second + 12 }
	if first > second { return first }
	return second
}

// Grid sizes advance from small to wide to large and back to small.
pub fn pane_size_next(size int) int {
	if size == 1 { return 2 }
	if size == 2 { return 3 }
	if size == 3 { return 1 }
	return 0
}
