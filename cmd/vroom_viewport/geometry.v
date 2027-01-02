module main

// Keep fractional CSS pixels all the way to scrollTo. These functions are
// exercised in the shipped WASM, separately from the integer proofs.
pub fn viewport_near(a f64, b f64) bool {
	return a - b < 1.0 && b - a < 1.0
}

pub fn viewport_clamp(goal f64, extent f64, client f64) f64 {
	if goal < extent - client { return goal }
	return extent - client
}

pub fn viewport_moved(at f64, made f64, extent f64, client f64) bool {
	return !viewport_near(at, made) && !(at < made && viewport_near(at, extent - client))
}

pub fn viewport_max(a f64, b f64) f64 {
	if a > b { return a }
	return b
}

// 0 count this edge, 1 skip a boxless wrapper, 2 inspect a filling box.
pub fn viewport_box(height f64, contents bool, bottom f64, limit f64) int {
	if height == 0.0 && contents { return 1 }
	if bottom > limit - 1.0 { return 2 }
	return 0
}

pub fn viewport_grew(h f64, w f64, edge f64, high_h f64, high_w f64, high_edge f64) bool {
	return h > high_h || w > high_w || edge > high_edge
}

pub fn viewport_target(top f64, border f64, origin f64, offset f64, scroll f64) f64 {
	return top + border - origin - offset + scroll
}
