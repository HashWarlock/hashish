module main

fn space(c int) bool {
	return c == 32 || (c >= 9 && c <= 13) || c == 160 || c == 0x1680
		|| (c >= 0x2000 && c <= 0x200a) || c == 0x2028 || c == 0x2029 || c == 0x202f
		|| c == 0x205f || c == 0x3000 || c == 0xfeff
}

fn equals(row int, start int, end int, literal string) bool {
	if end - start != literal.len { return false }
	for i := 0; i < literal.len; i++ {
		if lower(WASM.unit(row, start + i)) != literal[i] { return false }
	}
	return true
}

fn stage(row int, start int, end int) bool {
	return equals(row, start, end, 'plan') || equals(row, start, end, 'design')
		|| equals(row, start, end, 'build') || equals(row, start, end, 'verify')
		|| equals(row, start, end, 'release') || equals(row, start, end, 'operate')
		|| equals(row, start, end, 'respond') || equals(row, start, end, 'retire')
}

// Return the start of the part to score, or -1 for an invalid query.
// The stage must be exact when a slash is present. A fragment without
// a slash can name any part of a path, including its extension.
fn fragment(start int, end int) int {
	if end - start > 64 { return -1 }
	mut offset := start
	mut dot := false
	for i := start; i < end; i++ {
		c := lower(WASM.unit(0, i))
		if c == `/` {
			if offset != start || !stage(0, start, i) { return -1 }
			offset = i + 1
		} else if c == `.` {
			if dot || (offset != start && i == offset) { return -1 }
			dot = true
		} else if !word(c) && c != `-` && c != `_` {
			return -1
		}
	}
	return offset
}

// Only the last 66 UTF-16 units preceding the caret are available. This
// includes a full 64-unit path, its trigger and the preceding delimiter.
pub fn token() int {
	n := WASM.unit(0, -1)
	if n < 1 || n > 66 { return -1 }
	for i := n - 1; i >= 0; i-- {
		c := WASM.unit(0, i)
		if c == `@` {
			if i > 0 && !space(WASM.unit(0, i - 1)) { return -1 }
			if fragment(i + 1, n) < 0 { return -1 }
			return i
		}
		if space(c) { break }
	}
	return -1
}

// Mirror roomfs.valid_path, including Windows device stems. Only the
// query may be case folded. A returned path keeps its stored identity.
fn valid_path(row int) bool {
	n := WASM.unit(row, -1)
	if n < 1 || n > 64 { return false }
	mut start := 0
	mut dot := -1
	for i := 0; i < n; i++ {
		c := WASM.unit(row, i)
		if c == `/` {
			if start != 0 || !stage(row, 0, i) { return false }
			start = i + 1
		} else if c == `.` {
			if start == 0 || i == start || dot != -1 { return false }
			dot = i
		} else if !word(c) && (i == start || (c != `-` && c != `_`)) {
			return false
		}
	}
	if dot < 0 || !(equals(row, dot + 1, n, 'md') || equals(row, dot + 1, n, 'txt')
		|| equals(row, dot + 1, n, 'json')) { return false }
	if equals(row, start, dot, 'con') || equals(row, start, dot, 'prn')
		|| equals(row, start, dot, 'aux') || equals(row, start, dot, 'nul') { return false }
	if dot - start == 4 && (equals(row, start, dot - 1, 'com') || equals(row, start, dot - 1, 'lpt')) {
		c := WASM.unit(row, dot - 1)
		if c >= `0` && c <= `9` { return false }
	}
	return true
}
