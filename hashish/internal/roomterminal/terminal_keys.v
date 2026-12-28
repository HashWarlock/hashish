module roomterminal

// VT key and paste encoding for the default modes in the pinned Roam
// terminal. Mode flags come from the trusted renderer, never the wire.
const cursor_keys = {
	'ArrowUp':    'A'
	'ArrowDown':  'B'
	'ArrowRight': 'C'
	'ArrowLeft':  'D'
	'Home':       'H'
	'End':        'F'
	'F1':         'P'
	'F2':         'Q'
	'F3':         'R'
	'F4':         'S'
}

const tilde_keys = {
	'Insert':   2
	'Delete':   3
	'PageUp':   5
	'PageDown': 6
	'F5':       15
	'F6':       17
	'F7':       18
	'F8':       19
	'F9':       20
	'F10':      21
	'F11':      23
	'F12':      24
	'F13':      25
	'F14':      26
	'F15':      28
	'F16':      29
	'F17':      31
	'F18':      32
	'F19':      33
	'F20':      34
	'F21':      42
	'F22':      43
	'F23':      44
	'F24':      45
}

fn terminal_character(ch rune, flags int) string {
	prefix := if flags & 2 != 0 { '\x1b' } else { '' }
	if flags & 4 == 0 { return prefix + ch.str() }
	if ch >= `A` && ch <= `Z` && flags & 1 != 0 { return '\x1b[${int(ch) + 32};${flags + 1}u' }
	if ch == `@` && flags & 1 != 0 { return '\x1b[64;${flags + 1}u' }
	// Distinguish Ctrl+I and Ctrl+M from Tab and Enter.
	if ch in [`I`, `M`, `i`, `m`] { return '\x1b[${int(ch)};${flags + 1}u' }
	code := match ch {
		`a`...`z` { int(ch) - 96 }
		`A`...`Z` { int(ch) - 64 }
		` `, `2`, `@` { 0 }
		`3`...`7` { int(ch) - 24 }
		`8`, `?` { 127 }
		`\\` { 28 }
		`]` { 29 }
		`^`, `~` { 30 }
		`/`, `_` { 31 }
		`0`, `1`, `9` { int(ch) }
		else { return '\x1b[${int(ch)};${flags + 1}u' }
	}
	return prefix + u8(code).ascii_str()
}

fn terminal_key_bytes(key string, ctrl bool, alt bool, shift bool, application bool) string {
	flags := int(shift) + 2 * int(alt) + 4 * int(ctrl)
	prefix := if alt { '\x1b' } else { '' }
	if key == 'Backspace' { return prefix + if ctrl { '\x08' } else { '\x7f' } }
	if key in ['Enter', 'Escape', 'Tab'] {
		if key == 'Tab' && flags == 1 { return '\x1b[Z' }
		code := if key == 'Enter' {
			13
		} else if key == 'Tab' {
			9
		} else {
			27
		}
		if ctrl || shift { return '\x1b[27;${flags + 1};${code}~' }
		return prefix + u8(code).ascii_str()
	}
	if key in cursor_keys {
		end := cursor_keys[key]
		if flags != 0 {
			if key == 'F3' { return '\x1b[13;${flags + 1}~' }
			return '\x1b[1;${flags + 1}${end}'
		}
		return if application || key.starts_with('F') { '\x1bO' + end } else { '\x1b[' + end }
	}
	if key in tilde_keys {
		param := if flags > 0 { ';${flags + 1}' } else { '' }
		return '\x1b[${tilde_keys[key]}${param}~'
	}
	chars := key.runes()
	if chars.len != 1 || chars[0] < 32 || (chars[0] >= 127 && chars[0] <= 159) { return '' }
	return terminal_character(chars[0], flags)
}

fn terminal_paste(value string, bracketed bool) []u8 {
	mut bytes := value.bytes()
	for i, ch in bytes {
		// Ghostty strips the escape and line-editor controls that can
		// break out of bracketed paste. Preserve tabs and UTF-8.
		if ch in [u8(0), 3, 4, 5, 8, 15, 17, 18, 19, 21, 22, 23, 26, 27, 28, 127] {
			bytes[i] = 32
		} else if ch == 10 && !bracketed {
			bytes[i] = 13
		}
	}
	if !bracketed { return bytes }
	mut out := '\x1b[200~'.bytes()
	out << bytes
	out << '\x1b[201~'.bytes()
	return out
}
