module chord

// Port of Pi packages/chord/src/tui/frames.ts (MIT, docs/vroom/PI-LICENSE).
import encoding.utf8

pub const frame_units = 16 * 1024

// split_frames groups one complete write by UTF-16 length. A single escape
// can exceed the limit and is kept whole. This is framing, never filtering.
// Every frame still needs a size check and filtering before terminal output.
pub fn split_frames(data string) ![]string {
	if !utf8.validate_str(data) {
		return error('Expected UTF-8 frame data')
	}
	if data.len <= frame_units {
		return [data]
	}
	mut frames := []string{}
	mut start := 0
	mut cursor := 0
	mut units := 0
	for cursor < data.len {
		mut end := cursor + 1
		mut count := 1
		if data[cursor] == 0x1b {
			end, count = frame_escape(data, cursor)
		} else if data[cursor] >= 0x80 {
			width := utf8_char_len(data[cursor])
			end = cursor + width
			if width == 4 {
				count = 2
			}
		}
		if units + count > frame_units && cursor > start {
			frames << data[start..cursor]
			start = cursor
			units = 0
		}
		units += count
		cursor = end
	}
	frames << data[start..]
	return frames
}

// Return the next byte offset and the UTF-16 unit count. Unlike output
// stripping, an unterminated string owns the entire remainder of the write.
fn frame_escape(data string, start int) (int, int) {
	if start + 1 == data.len {
		return data.len, 1
	}
	kind := data[start + 1]
	mut cursor := start + 2
	if kind in [`]`, `P`, `X`, `^`, `_`] {
		mut count := 2
		for cursor < data.len {
			if data[cursor] == 7 {
				return cursor + 1, count + 1
			}
			if data[cursor] == 0x1b && cursor + 1 < data.len && data[cursor + 1] == `\\` {
				return cursor + 2, count + 2
			}
			width := utf8_char_len(data[cursor])
			count += if width == 4 { 2 } else { 1 }
			cursor += width
		}
		return cursor, count
	}
	if kind == `[` {
		for cursor < data.len && data[cursor] >= 0x20 && data[cursor] <= 0x3f {
			cursor++
		}
		if cursor == data.len {
			return cursor, cursor - start
		}
	} else {
		cursor = start + 1
	}
	// A malformed CSI final or ESC introducer can be a non-BMP scalar.
	// Keep both units together even if Pi takes just the high surrogate.
	width := utf8_char_len(data[cursor])
	return cursor + width, cursor - start + if width == 4 { 2 } else { 1 }
}
