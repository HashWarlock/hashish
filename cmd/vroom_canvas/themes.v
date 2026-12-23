module main

// Fixed built-in contributions, in order. Zero represents a missing
// preference. A wrong-mode pick falls back to the first of that mode.
pub fn active_theme(light int, dark int, night bool) int {
	if night {
		if dark == cmd_midnight { return dark }
		return cmd_midnight
	}
	if light == cmd_grove { return cmd_grove }
	return cmd_paper
}

// Keep explicit themes fixed. System preferences track the media query
// without changing the stored preference or creating a layout revision.
pub fn pane_theme(pick int, night bool) int {
	if pick == cmd_system { return active_theme(0, 0, night) }
	if pick == cmd_systemgrove { return active_theme(cmd_grove, cmd_midnight, night) }
	if pick >= cmd_paper && pick <= cmd_midnight { return pick }
	return 0
}

pub fn next_theme(pick int) int {
	if pick == cmd_paper { return cmd_midnight }
	if pick == cmd_midnight { return cmd_grove }
	if pick == cmd_grove { return cmd_system }
	if pick == cmd_system { return cmd_systemgrove }
	return cmd_paper
}
