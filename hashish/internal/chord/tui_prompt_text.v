module chord

// Inert decisions from packages/chord/src/node/tui/actions.ts (MIT,
// docs/vroom/PI-LICENSE). No clipboard, browser or filesystem access.
import encoding.utf8
import unicode

pub const max_terminal_attachment = 16 * 1024 * 1024
const max_prompt_path = 4096

// Pi counts displayed characters and held frame sizes in UTF-16 units.
// This is deliberately distinct from byte, rune and terminal cell counts.
fn prompt_units(value string) int {
	mut n := 0
	for b in value {
		if b < 0x80 || b >= 0xc0 { n++ }
		if b >= 0xf0 { n++ }
	}
	return n
}

fn hidden_prompt_character(ch rune) bool {
	if ch < 0x80 { return ch < 32 || ch == 127 }
	return unicode.category(ch) in [unicode.cat_cc, unicode.cat_cf]
}

// Pi wraps each visible character conservatively. It charges two cells
// for all non-ASCII scalars, even if the terminal draws just one cell.
fn wrap_prompt(line string, width int) []string {
	mut rows := []string{}
	mut row := []rune{}
	mut used := 0
	for ch in line.runes() {
		if hidden_prompt_character(ch) { continue }
		cells := if ch <= 126 { 1 } else { 2 }
		if used + cells > width {
			rows << row.string()
			row.clear()
			used = 0
		}
		row << ch
		used += cells
	}
	rows << row.string()
	return rows
}

fn prompt_rows(lines []string, columns int) []string {
	mut result := []string{}
	for line in lines {
		result << wrap_prompt(line, int_max(10, columns - 2))
	}
	return result
}

// Keep only the preview while scanning. A megabyte of newlines must not
// allocate a million individual strings. Tabs count in the question but
// are removed from visible rows. The hidden count excludes line breaks.
fn copy_question(text string, columns int) ![]string {
	if text.len > max_pipe_header || !utf8.validate_str(text) {
		return error('Invalid clipboard preview')
	}
	width := int_max(10, columns - 2) - 2
	mut shown := []string{}
	mut row := []rune{}
	mut used := 0
	mut lines := 1
	mut hidden := 0
	for ch in text.runes() {
		if (ch < 32 && ch != `\n` && ch != `\t`) || (ch >= 127 && ch <= 159)
			|| (ch >= 0x202a && ch <= 0x202e) || (ch >= 0x2066 && ch <= 0x2069) {
			return error('Control character in clipboard preview')
		}
		if ch == `\n` {
			lines++
		} else if hidden_prompt_character(ch) {
			continue
		}
		if shown.len < 5 {
			cells := if ch <= 126 { 1 } else { 2 }
			if ch == `\n` || used + cells > width {
				shown << '  ' + row.string()
				row.clear()
				used = 0
			}
			if ch != `\n` && shown.len < 5 {
				row << ch
				used += cells
				continue
			}
		}
		if ch != `\n` { hidden += if ch > 0xffff { 2 } else { 1 } }
	}
	if shown.len < 5 { shown << '  ' + row.string() }
	if hidden > 0 { shown << '  … and ' + hidden.str() + ' more characters' }
	label := if lines == 1 { 'line' } else { 'lines' }
	shown << 'Copy these ' + prompt_units(text).str() + ' characters (' + lines.str() + ' ' + label + ')? [y/N]'
	return shown
}

// A conservative subset of WHATWG URL parsing. The host must already
// be canonical ASCII DNS, with an optional decimal port. Never display
// decoded path data or a different target from the one being reviewed.
fn open_question(url string) ![]string {
	if url.len > max_prompt_path || (!url.starts_with('https://') && !url.starts_with('http://')) {
		return error('Unsupported preview URL')
	}
	for b in url {
		if b < 0x21 || b > 0x7e || b in [`\\`, `"`, `<`, `>`, `'`, `{`, `}`, 0x60] {
			return error('Unsupported preview URL')
		}
	}
	tail := url.all_after_first('://')
	host := tail.all_before('/')
	domain := host.all_before(':')
	if domain.len == 0 || domain.len > 253 || !domain.all_after_last('.').bytes().all(it.is_letter()) {
		return error('Unsupported preview host')
	}
	for part in domain.split('.') {
		if part.len == 0 || part.len > 63 || part.starts_with('-') || part.ends_with('-')
			|| part.starts_with('xn--') || !part.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it == `-`) {
			return error('Unsupported preview host')
		}
	}
	if host != domain {
		port := host.all_after_first(':')
		if port.len == 0 || port.len > 5 || port.starts_with('0') || !port.bytes().all(it.is_digit())
			|| port.int() > 65535 || (port == '80' && url.starts_with('http:'))
			|| (port == '443' && url.starts_with('https:')) {
			return error('Unsupported preview port')
		}
	}
	for part in tail.all_before('?').all_before('#').split('/') {
		if part.to_lower().replace('%2e', '.') in ['.', '..'] {
			return error('Unsupported preview path')
		}
	}
	href := if tail == host { url + '/' } else { url }
	return ['  ' + href, 'Open ' + host + ' in the browser? [y/N]']
}

fn windows_device(segment string) bool {
	name := segment.all_before('.').to_lower()
	if name in ['con', 'prn', 'aux', 'nul', 'conin$', 'conout$'] { return true }
	return name.len == 4 && name[3].is_digit() && name[..3] in ['com', 'lpt']
}

// Check the spelling before any lookup. This says nothing about links,
// device identity, authorization or whether a file actually exists.
pub fn prompt_path_allowed(path string, windows bool) bool {
	if path.len == 0 || path.len > max_prompt_path || !utf8.validate_str(path)
		|| path.starts_with(' ') || path.ends_with(' ') || path.contains('  ') {
		return false
	}
	for ch in path.runes() {
		if hidden_prompt_character(ch) || (ch != ` ` && unicode.is_space(ch)) { return false }
	}
	if windows {
		normal := path.replace('\\', '/')
		if normal.starts_with('//') { return false }
		for segment in normal.split('/') {
			if windows_device(segment) { return false }
		}
	}
	return true
}

// Only normalized absolute paths. A caller would have to expand home
// and resolve relative names lexically in a trusted directory first.
fn attach_question(path string, windows bool, linked bool) ![]string {
	if !prompt_path_allowed(path, windows) { return error('Invalid attachment path') }
	separator := if windows { '\\' } else { '/' }
	prefix := if windows { 3 } else { 1 }
	if path.len <= prefix || path[prefix - 1] != separator[0]
		|| (windows && (!path[0].is_letter() || path[1] != `:` || path.contains('/'))) {
		return error('Expected an absolute attachment path')
	}
	for part in path[prefix..].split(separator) {
		if part in ['', '.', '..'] || (windows && (part.contains(':') || part.ends_with('.') || part.ends_with(' '))) {
			return error('Invalid attachment segment')
		}
	}
	name := path.all_after_last(separator)
	directory := path[..int_max(prefix, path.len - name.len - 1)]
	question := if linked {
		'It links here. Attach this file? [y/N]'
	} else {
		'Attach this file? [y/N]'
	}
	return ['File: ' + name, 'In:   ' + directory, question]
}

pub struct PromptFileIdentity {
pub:
	device u64
	inode  u64
}

// A separate adapter must obtain both identities from trusted metadata,
// first on the path shown and then on the nonblocking, no-follow handle.
pub fn prompt_file_matches(shown PromptFileIdentity, opened PromptFileIdentity, regular bool, bytes i64) bool {
	return shown == opened && regular && bytes >= 0 && bytes <= max_terminal_attachment
}
