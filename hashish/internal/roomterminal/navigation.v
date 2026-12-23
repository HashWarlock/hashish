module roomterminal

// Keyboard selection and centering from Pi packages/tui/src/components/select-list.ts.
// Roam aliases follow apps/roam/plugins/terminals/keys.ts (MIT, docs/vroom/PI-LICENSE).
pub struct Navigation {
pub:
	index    int
	start    int
	end      int
	activate bool
	back     bool
}

// Accept one complete named key or legacy terminal sequence. Keep unrelated
// modifiers, incomplete escapes and compound input inert.
fn navigation_key(key string) string {
	return match key {
		'up', 'Up', 'ArrowUp', '\x1b[A', '\x1bOA' { 'up' }
		'down', 'Down', 'ArrowDown', '\x1b[B', '\x1bOB' { 'down' }
		'pageup', 'pageUp', 'PageUp', 'PgUp', 'PPage', '\x1b[5~', '\x1b[[5~' { 'pageup' }
		'pagedown', 'pageDown', 'PageDown', 'PgDn', 'NPage', '\x1b[6~', '\x1b[[6~' { 'pagedown' }
		'home', 'Home', '\x1b[H', '\x1bOH', '\x1b[1~', '\x1b[7~' { 'home' }
		'end', 'End', '\x1b[F', '\x1bOF', '\x1b[4~', '\x1b[8~' { 'end' }
		'enter', 'Enter', '\r', '\n', '\x1bOM' { 'enter' }
		'escape', 'Escape', '\x1b', 'C-[', '^[' { 'escape' }
		'ctrl+c', 'C-c', 'C-C', '^c', '^C', '\x03' { 'ctrl+c' }
		else { '' }
	}
}

// navigate computes the zero-based cursor and half-open visible range.
// The height counts body rows. Pass an empty key to redraw after a resize
// or a change in the number of items. Empty lists have no active item.
pub fn navigate(key string, index int, count int, height int) Navigation {
	action := navigation_key(key)
	back := action in ['escape', 'ctrl+c']
	if count <= 0 {
		return Navigation{
			back: back
		}
	}
	last := count - 1
	rows := if height > 0 { height } else { 1 }
	mut at := if index < 0 {
		0
	} else if index > last {
		last
	} else {
		index
	}
	match action {
		'up' { at = if at == 0 { last } else { at - 1 } }
		'down' { at = if at == last { 0 } else { at + 1 } }
		'pageup' { at = if at < rows { 0 } else { at - rows } }
		'pagedown' { at = if last - at < rows { last } else { at + rows } }
		// Direct jumps are Vroom additions to the shared Pi list controls.
		'home' { at = 0 }
		'end' { at = last }
		else {}
	}
	// Bound the window before adding the row count, even at max_int.
	shown := if rows < count { rows } else { count }
	center := at - rows / 2
	first := if center < 0 {
		0
	} else if center > count - shown {
		count - shown
	} else {
		center
	}
	return Navigation{
		index:    at
		start:    first
		end:      first + shown
		activate: action == 'enter'
		back:     back
	}
}
