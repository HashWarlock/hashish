module main

// Shared with the browser's numeric command dictionary. Catalog names
// stay in the browser. A panel number always refers to the saved order.
// The first seven entries are also the existing action numbers.
const mobile_previous = 1
const mobile_next = 2
const mobile_help = 3
const mobile_panels = 4
const mobile_map = 5
const mobile_initial = 6
const mobile_ready = 7
const mobile_back = 8
const mobile_matrix = 9
const mobile_panel = 10

// Negative actions select a one-based panel, 8 reports a missing panel.
// Zero lets a nonnumeric name continue through the shared pane grammar.
fn numbered_panel(panels int, number int) int {
	if number < 1 { return 0 }
	if panels > 48 { return 8 }
	if number > panels { return 8 }
	return -number
}

pub fn mobile_command(count int, word int, slash bool, number int, panels int) int {
	if count == 2 {
		if word == mobile_panel { return numbered_panel(panels, number) }
		return 0
	}
	if count != 1 { return 0 }
	if word == mobile_back { return mobile_previous }
	if word == mobile_matrix { return mobile_map }
	if u32(word) > mobile_ready { return 0 }
	if word > 0 { return word }
	if slash { return numbered_panel(panels, number) }
	return 0
}

// All navigation sources step through the same visible tile order.
pub fn panel_index(count int, current int, delta int) int {
	if u32(count - 1) >= 48 { return -1 }
	if u32(current) >= u32(count) { return -1 }
	if delta != -1 && delta != 1 { return -1 }
	return (current + delta + count) % count
}

// A left swipe reveals the next panel. Require a mostly horizontal
// movement of 15% of the viewport, bounded between 44 and 96 CSS pixels.
pub fn panel_swipe(dx f64, dy f64, width f64) int {
	if !(width > 0.0) { return 0 }
	if width > 2147483647.0 { return 0 }
	mut threshold := width * 0.15
	if threshold < 44.0 { threshold = 44.0 }
	if threshold > 96.0 { threshold = 96.0 }
	horizontal := if dx < 0.0 { -dx } else { dx }
	vertical := if dy < 0.0 { -dy } else { dy }
	if !(horizontal <= 2147483647.0) { return 0 }
	if !(horizontal >= threshold) { return 0 }
	if !(horizontal >= 1.5 * vertical) { return 0 }
	if dx < 0.0 { return 1 }
	return -1
}

// Keys 1..6 are Left, Right, /, ?, Escape and V. Keys 7..15 are 1..9.
// Target 1 is the editor. Preserve caret movement and browser history.
pub fn mobile_key(key int, target int, ctrl bool, meta bool, shift bool, alt bool, repeated bool,
	composing bool, key_code int, prevented bool, panels int) int {
	if u32(target) > 1 { return 0 }
	if ctrl { return 0 }
	if meta { return 0 }
	if repeated { return 0 }
	if !key_available(composing, key_code, prevented) { return 0 }
	if alt {
		if shift { return 0 }
		if key == 6 { return 6 }
		if key > 15 { return 0 }
		if key > 6 { return numbered_panel(panels, key - 6) }
		if target == 0 { return 0 }
		if key > 2 { return 0 }
	} else {
		// Typing ? requires Shift on some keyboards.
		if key == 4 {
			if target == 0 { return 4 }
			return 0
		}
		if shift { return 0 }
		if key == 5 { return 5 }
		if target == 1 { return 0 }
		if key > 3 { return 0 }
	}
	if key < 1 { return 0 }
	return key
}
