module main

// The browser dictionary is generated from these word numbers. Zero represents any other
// word. Only the first three and last word of a command can affect its
// grammar. Catalog names never cross the WebAssembly boundary.
const cmd_help = 1
const cmd_shortcuts = 2
const cmd_add = 3
const cmd_tile = 4
const cmd_library = 5
const cmd_undo = 6
const cmd_remove = 7
const cmd_reset = 8
const cmd_layout = 9
const cmd_panes = 10
const cmd_grid = 11
const cmd_balance = 12
const cmd_zoom = 13
const cmd_out = 14
const cmd_in = 15
const cmd_theme = 16
const cmd_details = 17
const cmd_open = 18
const cmd_summary = 19
const cmd_whats = 20
const cmd_here = 21
const cmd_what = 22
const cmd_is = 23
const cmd_status = 24
const cmd_explain = 25
const cmd_resize = 26
const cmd_left = 27
const cmd_right = 28
const cmd_up = 29
const cmd_down = 30
const cmd_split = 31
const cmd_with = 32
const cmd_switch = 33
const cmd_to = 34
const cmd_set = 35
const cmd_paper = 36
const cmd_grove = 37
const cmd_midnight = 38
const cmd_size = 39
const cmd_make = 40
const cmd_small = 41
const cmd_wide = 42
const cmd_large = 43
const cmd_move = 44
const cmd_go = 45
const cmd_select = 46
const cmd_why = 47
const cmd_tell = 48
const cmd_me = 49
const cmd_about = 50
const cmd_show = 51
const cmd_pin = 52
const cmd_blocked = 53
const cmd_system = 54
const cmd_systemgrove = 55

// The four result bytes are the action, optional argument, number of prefix
// words to skip and number of suffix words to skip. The browser resolves the
// remaining words against the viewer's current catalog.
fn command_target(action int, argument int, first int, trailing int) int {
	return action | (argument << 8) | (first << 16) | (trailing << 24)
}

fn command_token(word int) bool {
	return word >= 0 && word <= cmd_systemgrove
}

fn command_direction(word int) bool {
	return word >= cmd_left && word <= cmd_down
}

fn command_size(word int) bool {
	return word >= cmd_small && word <= cmd_large
}

fn command_theme(word int) bool {
	return (word >= cmd_paper && word <= cmd_midnight) || word == cmd_system || word == cmd_systemgrove
}

// An unrecognized command can still be an exact catalog name. Zero is
// reserved for invalid input and never selects an action.
pub fn pane_command(count int, a int, b int, c int, last int, zoomed int, current int) int {
	if count < 1 || count > 300 || !command_token(a) || !command_token(b)
		|| !command_token(c) || !command_token(last) || zoomed < 0 || zoomed > 1
		|| current < 0 || current > 1 {
		return 0
	}
	if (count == 1 && (b != 0 || c != 0 || a != last))
		|| (count == 2 && (c != 0 || b != last)) || (count == 3 && c != last) {
		return 0
	}
	if count == 1 {
		if a == cmd_help || a == cmd_shortcuts { return cmd_help }
		if a == cmd_add || a == cmd_library { return cmd_library }
		if a == cmd_undo || a == cmd_remove || a == cmd_panes || a == cmd_grid
			|| a == cmd_balance || a == cmd_zoom || a == cmd_theme {
			return a
		}
		if a == cmd_details || a == cmd_open { return cmd_details }
		if current == 1 && (a == cmd_summary || a == cmd_status || a == cmd_explain) {
			return cmd_summary
		}
	}
	if count == 2 {
		if a == cmd_add && b == cmd_tile { return cmd_library }
		if a == cmd_remove && b == cmd_tile { return cmd_remove }
		if a == cmd_reset && b == cmd_layout { return cmd_reset }
		if a == cmd_balance && b == cmd_panes { return cmd_balance }
		if a == cmd_zoom && (b == cmd_tile || (zoomed == 1 && b == cmd_out)
			|| (zoomed == 0 && b == cmd_in)) {
			return cmd_zoom
		}
		if current == 1 && a == cmd_whats && b == cmd_here { return cmd_summary }
		if a == cmd_resize && command_direction(b) {
			return command_target(cmd_resize, b, 0, 0)
		}
	}
	if count == 3 && current == 1 && a == cmd_what && b == cmd_is && c == cmd_here {
		return cmd_summary
	}
	if count >= 2 && a == cmd_split && (b == cmd_right || b == cmd_down) {
		skip := if count > 3 && c == cmd_with { 3 } else { 2 }
		return command_target(cmd_split, b, skip, 0)
	}
	if (count == 3 && a == cmd_theme && b == cmd_system && c == cmd_grove)
		|| (count == 4 && ((a == cmd_switch && b == cmd_to) || (a == cmd_set && b == cmd_theme))
		&& c == cmd_system && last == cmd_grove) {
		return command_target(cmd_theme, cmd_systemgrove, 0, 0)
	}
	if a == cmd_theme && command_theme(b) && (count == 2 || (count == 3 && c == cmd_theme)) {
		return command_target(cmd_theme, b, 0, 0)
	}
	if ((a == cmd_switch && b == cmd_to) || (a == cmd_set && b == cmd_theme))
		&& command_theme(c) && (count == 3 || (count == 4 && last == cmd_theme)) {
		return command_target(cmd_theme, c, 0, 0)
	}
	// Sizes and directions allow a bare argument, a verb and argument or
	// a verb followed by "tile" and the argument.
	tile_verb := count == 2 || (count == 3 && b == cmd_tile)
	if current == 1 && command_size(last) && (count == 1
		|| (tile_verb && (a == cmd_size || a == cmd_resize || a == cmd_make))) {
		return command_target(cmd_size, last, 0, 0)
	}
	if command_direction(last) && (count == 1
		|| (tile_verb && (a == cmd_move || a == cmd_go || a == cmd_select))) {
		action := if a == cmd_move { cmd_move } else { cmd_go }
		return command_target(action, last, 0, 0)
	}

	mut skip := 0
	mut action := cmd_show
	if count > 3 && a == cmd_tell && b == cmd_me && c == cmd_about {
		skip = 3
	} else if count > 2 && (a == cmd_why || a == cmd_what) && b == cmd_is {
		skip = 2
	} else if count > 1 {
		if a == cmd_add || a == cmd_pin {
			skip = 1
			action = cmd_add
		} else if a == cmd_open {
			skip = 1
			action = cmd_open
		} else if a == cmd_explain || a == cmd_show || a == cmd_select {
			skip = 1
		}
	}
	trailing := if skip > 0 && count > skip + 1 && last == cmd_blocked { 1 } else { 0 }
	return command_target(action, 0, skip, trailing)
}
