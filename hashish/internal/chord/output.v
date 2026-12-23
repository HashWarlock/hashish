module chord

import encoding.utf8

pub enum Retain {
	head
	tail
}

pub struct OutputLimits {
pub:
	max_bytes int
	max_lines int
	retain    Retain
}

pub struct OutputSlice {
pub:
	text          string
	bytes         int
	dropped_bytes int
	dropped_lines int
}

// V strings already contain UTF-8 bytes. The decoder replaces malformed
// input with U+FFFD before measuring the stream, so it counts as three.
pub fn utf8_byte_length(content string) int {
	return content.len
}

// Work directly on a V string or a byte chunk. Converting the complete
// input to []u8 would copy it even for a tiny retained window.
fn previous_boundary[T](data T, index int) int {
	mut end := index
	for end > 0 && end < data.len && (data[end] & 0xc0) == 0x80 {
		end--
	}
	return end
}

// Last character boundary at or before a byte offset in decoded UTF-8.
pub fn character_end(bytes []u8, index int) int {
	return previous_boundary(bytes, index)
}

fn output_head_end(text string, limits OutputLimits) int {
	stop := int_min(limits.max_bytes, text.len)
	mut lines := 0
	mut end := 0
	for i in 0 .. stop {
		if text[i] == `\n` {
			end = i + 1
			lines++
			if lines == limits.max_lines { return end }
		}
	}
	if stop == text.len { return stop }
	if end > 0 { return end }
	return previous_boundary(text, stop)
}

fn output_tail_start(text string, limits OutputLimits) int {
	mut from := int_max(0, text.len - limits.max_bytes)
	// A final LF closes the last line. An LF immediately before the byte
	// window makes that entire window eligible for retention.
	mut i := text.len - 1
	if i >= 0 && text[i] == `\n` { i-- }
	mut lines := 0
	mut start := 0
	for i >= 0 && i >= from - 1 {
		if text[i] == `\n` {
			start = i + 1
			lines++
			if lines == limits.max_lines { return start }
		}
		i--
	}
	if from == 0 { return 0 }
	if start > 0 { return start }
	for from < text.len && (text[from] & 0xc0) == 0x80 {
		from++
	}
	return from
}

fn output_lines(text string) int {
	if text.len == 0 { return 0 }
	return text.count('\n') + if text[text.len - 1] == `\n` { 0 } else { 1 }
}

// Retain whole lines where possible. A single oversized line can be cut
// on a character boundary. Measure the exact slice before sanitizing it.
pub fn bound_output(text string, limits OutputLimits) !OutputSlice {
	if limits.max_bytes < 0 || limits.max_lines < 0 {
		return error('Output limits must be nonnegative')
	}
	if !utf8.validate_str(text) { return error('Expected UTF-8 output') }
	if limits.max_bytes == 0 || limits.max_lines == 0 {
		return OutputSlice{'', 0, text.len, output_lines(text)}
	}
	mut start := 0
	mut end := text.len
	match limits.retain {
		.head { end = output_head_end(text, limits) }
		.tail { start = output_tail_start(text, limits) }
	}
	if start == 0 && end == text.len { return OutputSlice{text, text.len, 0, 0} }
	kept := text[start..end]
	return OutputSlice{kept, kept.len, text.len - kept.len, output_lines(text) - output_lines(kept)}
}

// Match Chord's 7-bit escape alternatives in order. A malformed string
// or CSI can still have a valid short ESC form. Preserve its remaining
// text, including any subsequent escape sequences.
fn escape_end(text string, at int) int {
	first := at + 1
	if first == text.len { return first }
	if text[first] in [`]`, `P`, `X`, `^`, `_`] { // OSC, DCS, SOS, PM, APC
		mut i := first + 1
		for i < text.len {
			if text[i] == 0x07 { return i + 1 }
			if text[i] == 0x1b {
				if i + 1 < text.len && text[i + 1] == `\\` { return i + 2 }
				break
			}
			i++
		}
		return first + 1
	}
	if text[first] == `[` { // CSI
		mut i := first + 1
		for i < text.len && text[i] >= 0x30 && text[i] <= 0x3f { i++ }
		for i < text.len && text[i] >= 0x20 && text[i] <= 0x2f { i++ }
		if i < text.len && text[i] >= 0x40 && text[i] <= 0x7e { return i + 1 }
		return first + 1
	}
	mut i := first
	for i < text.len && text[i] >= 0x20 && text[i] <= 0x2f { i++ }
	if i < text.len && text[i] >= 0x30 && text[i] <= 0x7e { return i + 1 }
	return first
}

// Strip terminal escape sequences, C0 controls except TAB and LF, and
// interlinear annotation markers. Leave other Unicode text (even BOMs)
// intact. The common case with no removals returns the original string.
pub fn sanitize_output(text string) string {
	// Byte slices avoid allocating a string per escape or control.
	// Allocate only once we encounter a removal.
	mut data := []u8{}
	mut out := []u8{}
	mut i := 0
	mut start := 0
	for i < text.len {
		c := text[i]
		if c >= 0x80 {
			point, width := utf8.decode_rune_at(text, i)
			if width > 1 && (point < 0xfff9 || point > 0xfffb) {
				i += width
				continue
			}
		} else if c >= 0x20 || c == `\t` || c == `\n` {
			i++
			continue
		}
		if start == 0 {
			data = text.bytes()
			out = []u8{cap: text.len}
		}
		if i > start { out << data[start..i] }
		if c >= 0x80 {
			_, width := utf8.decode_rune_at(text, i)
			if width == 1 { out << [u8(0xef), 0xbf, 0xbd] }
			i += width
		} else {
			i = if c == 0x1b { escape_end(text, i) } else { i + 1 }
		}
		start = i
	}
	if start == 0 { return text }
	if start < text.len { out << data[start..] }
	return out.bytestr()
}
