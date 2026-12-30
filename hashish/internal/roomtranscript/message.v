module roomtranscript

// Adapted from Pi transcript/quote-text.ts and steps-route.ts (MIT,
// docs/vroom/PI-LICENSE). Offsets address UTF-16 code units, as in the
// original editor. Only explicitly supplied display text enters this layer.
import hashish.internal.contracts

pub struct QuotedLine {
pub:
	text string
	at   int
}

pub struct MessagePart {
pub:
	kind  string
	text  string
	at    int
	lines []QuotedLine
}

// ECMAScript whitespace and line terminators. In particular, U+0085 is
// ordinary text and a byte-order mark at either edge is whitespace.
fn space(c rune) bool {
	return (c >= 9 && c <= 13) || (c >= 0x2000 && c <= 0x200a)
		|| c in [32, 160, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff]
}

fn skip_space(s []rune, start int) int {
	mut i := start
	for i < s.len && space(s[i]) { i++ }
	return i
}

fn units(s []rune) int {
	mut n := s.len
	for c in s {
		if c > 0xffff { n++ }
	}
	return n
}

fn fence_marker(line []rune) (int, int) {
	mut i := 0
	for i < line.len && i < 4 && line[i] == ` ` { i++ }
	if i >= 4 || i == line.len || line[i] !in [rune(96), `~`] { return i, 0 }
	mut end := i + 1
	for end < line.len && line[end] == line[i] { end++ }
	if end - i < 3 { return i, 0 }
	return i, end - i
}

fn close_part(mut parts []MessagePart, lines []QuotedLine, quote bool) {
	if lines.len == 0 { return }
	text := lines.map(it.text).join('\n').runes()
	start := skip_space(text, 0)
	mut end := text.len
	for end > start && space(text[end - 1]) { end-- }
	if start == end { return }
	words := text[start..end].string()
	if quote {
		parts << MessagePart{ kind: 'quote', text: words, lines: lines.clone() }
	} else {
		parts << MessagePart{ kind: 'text', text: words, at: lines[0].at + units(text[..start]) }
	}
}

pub fn message_parts(text string) []MessagePart {
	mut parts := []MessagePart{}
	mut lines := []QuotedLine{}
	mut next := 0
	mut quote := false
	mut open := 0
	mut opener := rune(0)
	for raw in text.split('\n') {
		line := raw.runes()
		indent, marker := fence_marker(line)
		if marker > 0 {
			ch := line[indent]
			if open == 0 { opener = ch }
			open = contracts.transcript_fence(open, marker, ch == opener,
				skip_space(line, indent + marker) == line.len)
		}
		quoted := contracts.transcript_quoted(open, marker, indent, indent < line.len && line[indent] == `>`)
		if quoted != quote {
			close_part(mut parts, lines, quote)
			lines.clear()
			quote = quoted
		}
		mut start := 0
		if quoted {
			start = indent + 1
			if start < line.len && line[start] == ` ` { start++ }
		}
		// The stripped prefix contains only ASCII.
		lines << QuotedLine{raw[start..], next + start}
		next += units(line) + 1
	}
	close_part(mut parts, lines, quote)
	return parts
}

pub struct StepsSpot {
pub:
	conversation string
	run          string
	step         string
}

// The empty route is a valid overview. A malformed route has no value.
pub fn steps_route(parts []string) ?StepsSpot {
	key := parts[0] or { '' }
	run := parts[1] or { '' }
	step := parts[2] or { '' }
	valid := key.len > 0 && key.len <= 20 && key[0] != `0` && key.bytes().all(it.is_digit())
	if !contracts.transcript_route(parts.len, key.len, valid, run != '', step != '') { return none }
	return StepsSpot{key, run, step}
}

pub fn (spot StepsSpot) segments() []string {
	if spot.conversation == '' { return []string{} }
	if spot.step == '' { return [spot.conversation, spot.run] }
	return [spot.conversation, spot.run, spot.step]
}
