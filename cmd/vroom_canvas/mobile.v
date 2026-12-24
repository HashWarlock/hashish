module main

// Shared with the browser's numeric command dictionary. Only a whole,
// single-word command switches panels. Catalog lookups stay in pane_command.
const mobile_next = 1
const mobile_previous = 2
const mobile_back = 3
const mobile_help = 4
const mobile_panels = 5
const mobile_map = 6
const mobile_matrix = 7
const mobile_initial = 8
const mobile_ready = 9

pub fn mobile_command(count int, word int) int {
	if count != 1 { return 0 }
	if word == mobile_previous || word == mobile_back { return 1 }
	if word == mobile_next { return 2 }
	if word == mobile_help { return 3 }
	if word == mobile_panels { return 4 }
	if word == mobile_map || word == mobile_matrix { return 5 }
	if word == mobile_initial { return 6 }
	if word == mobile_ready { return 7 }
	return 0
}

// All navigation sources step through the same visible tile order.
pub fn panel_index(count int, current int, delta int) int {
	if count < 1 || count > 48 || current < 0 || current >= count
		|| (delta != -1 && delta != 1) {
		return -1
	}
	return (current + delta + count) % count
}

// A left swipe reveals the next panel. Require a mostly horizontal
// movement of 15% of the viewport, bounded between 44 and 96 CSS pixels.
pub fn panel_swipe(dx f64, dy f64, width f64) int {
	if !(width > 0.0 && width <= 2147483647.0 && dx >= -2147483647.0 && dx <= 2147483647.0
		&& dy >= -2147483647.0 && dy <= 2147483647.0) {
		return 0
	}
	mut threshold := width * 0.15
	if threshold < 44.0 { threshold = 44.0 }
	if threshold > 96.0 { threshold = 96.0 }
	horizontal := if dx < 0.0 { -dx } else { dx }
	vertical := if dy < 0.0 { -dy } else { dy }
	if horizontal < threshold || horizontal < 1.5 * vertical { return 0 }
	if dx < 0.0 { return 1 }
	return -1
}

// Keys 1..6 are Left, Right, /, ?, Escape and V. Target 1 is the editor.
// Preserve caret movement there and browser history shortcuts outside.
pub fn mobile_key(key int, target int, ctrl bool, meta bool, shift bool, alt bool, repeated bool,
	composing bool, key_code int, prevented bool) int {
	if target < 0 || target > 1 || ctrl || meta || repeated
		|| !key_available(composing, key_code, prevented) {
		return 0
	}
	// Typing ? requires Shift on some keyboards.
	if key == 4 && target == 0 && !alt { return 4 }
	if shift { return 0 }
	if key == 1 || key == 2 {
		if alt == (target == 1) { return key }
		return 0
	}
	if key == 6 && alt { return 6 }
	if alt { return 0 }
	if key == 3 && target == 0 { return 3 }
	if key == 5 { return 5 }
	return 0
}
