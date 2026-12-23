module chord

// Port of Pi packages/chord/src/node/tui/filter.ts (MIT, docs/vroom/PI-LICENSE).
import encoding.utf8

pub const max_terminal_frame = 64 * 1024

// filter_output checks one complete frame at the receiving boundary. It
// never resumes an incomplete escape from a previous write. Valid UTF-8
// always has at least as many bytes as its UTF-16 code unit count.
pub fn filter_output(output string) !string {
	if output.len > max_terminal_frame {
		return error('Terminal frame exceeds 64 KiB')
	}
	if !utf8.validate_str(output) { return error('Expected UTF-8 terminal frame') }
	mut cursor := 0
	mut start := 0
	mut bytes := []u8{}
	mut kept := []u8{}
	for cursor < output.len {
		before := cursor
		b := output[cursor]
		if b == 0x1b || (b == 0xc2 && output[cursor + 1] <= 0x9f) {
			end, allowed := terminal_escape(output, cursor)
			cursor = end
			if allowed { continue }
		} else if b >= 0x80 {
			cursor += utf8_char_len(b)
			continue
		} else {
			cursor++
			if b in [u8(9), 10, 13] || (b >= 0x20 && b != 0x7f) { continue }
		}
		// Allocate only for frames that need a removal. Copy whole runs
		// so a normal screen redraw can return its original string.
		if start == 0 {
			bytes = output.bytes()
			kept = []u8{cap: output.len}
		}
		if before > start { kept << bytes[start..before] }
		start = cursor
	}
	if start == 0 { return output }
	if start < output.len { kept << bytes[start..] }
	return kept.bytestr()
}

// ESC and UTF-8 encoded C1 introducers both take two bytes. Consume a
// non-ASCII final as a whole scalar, even for a malformed escape.
fn terminal_escape(text string, start int) (int, bool) {
	if start + 1 == text.len { return text.len, false }
	kind := text[start + 1]
	mut cursor := start + 2
	if kind == `[` || kind == 0x9b {
		params := cursor
		for cursor < text.len && text[cursor] >= 0x20 && text[cursor] <= 0x3f {
			cursor++
		}
		if cursor == text.len { return cursor, false }
		final := text[cursor]
		// C1 CSI is consumed but never forwarded. Limit the slice before
		// allocating even if an untrusted frame is entirely parameters.
		allowed := kind == `[` && cursor - params <= 128 && terminal_csi(text[params..cursor], final)
		return cursor + utf8_char_len(final), allowed
	}
	if kind in [u8(0x90), 0x98, 0x9d, 0x9e, 0x9f] || kind in [`]`, `P`, `X`, `^`, `_`] {
		// Drop OSC, DCS, SOS, PM and APC through BEL, ST or end of frame.
		for cursor < text.len {
			if text[cursor] == 7 { return cursor + 1, false }
			if cursor + 1 < text.len && ((text[cursor] == 0x1b && text[cursor + 1] == `\\`)
				|| (text[cursor] == 0xc2 && text[cursor + 1] == 0x9c)) {
				return cursor + 2, false
			}
			cursor++
		}
		return cursor, false
	}
	if text[start] == 0xc2 { return cursor, false }
	cursor = start + 1
	for cursor < text.len && text[cursor] >= 0x20 && text[cursor] <= 0x2f {
		cursor++
	}
	if cursor < text.len { cursor += utf8_char_len(text[cursor]) }
	return cursor, false
}

// All parameter and intermediate bytes reaching this function are ASCII.
// Each numeric run is limited to four digits, including any leading zeros.
fn terminal_csi(body string, final u8) bool {
	match final {
		`h`, `l` {
			return body in ['?25', '?2004', '?2026', '?1049', '?7', '?1000', '?1002', '?1006',
				'?1004']
		}
		`J`, `K` { return body in ['', '0', '1', '2'] }
		`s`, `u` { return body.len == 0 }
		`A`, `B`, `C`, `D`, `E`, `F`, `G`, `H`, `f`, `d`, `r`, `m` {}
		else { return false }
	}
	mut fields := 1
	mut digits := 0
	for b in body {
		if b >= `0` && b <= `9` {
			digits++
			if digits > 4 { return false }
		} else if b == `;` || (b == `:` && final == `m`) {
			if final == `r` && digits == 0 { return false }
			fields++
			digits = 0
		} else {
			return false
		}
	}
	return match final {
		`m` { true }
		`r` { body.len == 0 || (fields == 2 && digits > 0) }
		`H`, `f` { fields <= 2 }
		else { fields == 1 }
	}
}
