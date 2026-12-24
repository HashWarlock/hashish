module main

// These numbers also generate the browser's key dictionary. The four
// arrow positions match the pane directions used for movement and resizing.
const key_arrowleft = 1
const key_arrowright = 2
const key_arrowup = 3
const key_arrowdown = 4
const key_escape = 5
const key_enter = 6
const key_slash = 7
const key_question = 8
const key_a = 9
const key_r = 10
const key_t = 11
const key_h = 12
const key_v = 13
const key_z = 14
const key_b = 15

// Target is an ordinary control (0), tile (1), divider (2), editor (3)
// or the chat input (4). Zero leaves the key to the browser. Action 3
// only moves focus. All other actions consume the key, including repeated
// presses on single-shot controls (1).
pub fn pane_key(key int, target int, ctrl bool, meta bool, shift bool, alt bool, repeated bool,
	composing bool, key_code int, prevented bool, chat_open bool, zoomed bool) int {
	if key < key_arrowleft || key > key_b || target < 0 || target > 4
		|| !key_available(composing, key_code, prevented) {
		return 0
	}
	if key == key_escape && chat_open { return 2 } // Dismiss chat
	if target >= 3 {
		if key == key_escape && target == 4 { return 3 } // Return to the tile
		return 0
	}
	if target == 2 && !ctrl && !meta { return 0 }
	if alt && !ctrl && !meta && key == key_v {
		if repeated { return 1 } // One voice session per press
		return 4
	}
	if ctrl || meta || alt {
		if target == 1 && ctrl && alt && key <= key_arrowdown {
			if shift { return 9 } // Resize by ten points
			return 8 // Resize by five points
		}
		if (ctrl || meta) && key == key_z && !shift { return 5 } // Undo
		return 0
	}
	if key <= key_arrowdown {
		if shift { return 7 } // Move the tile
		return 6 // Move focus
	}
	if key == key_escape && zoomed { return 10 }
	if key == key_enter && target == 1 { return 11 }
	if repeated && ((key >= key_slash && key <= key_t) || (target == 1 && key >= key_h)) {
		return 1
	}
	if key == key_slash { return 12 }
	if key == key_question { return 13 }
	if key == key_a { return 14 }
	if key == key_r { return 15 }
	if key == key_t { return 16 }
	if target != 1 { return 0 }
	if key == key_z { return 10 }
	if key == key_h { return 17 }
	if key == key_v { return 18 }
	if key == key_b { return 19 }
	return 0
}
