module roomplugins

// Pi prompt argument rules, implemented on Unicode scalars. See docs/vroom/PI-LICENSE.
// Only the public offsets use the browser's UTF-16 coordinate system.
import encoding.utf8
import hashish.internal.contracts
import strings

const prompt_invalid = 'Invalid Vroom prompt template'

pub struct PromptSpan {
pub:
	at  int
	end int
}

pub struct PromptFill {
pub:
	text  string
	spans []int
}

struct PromptArgument {
	text  string
	units int
	chips []PromptPosition
}

struct PromptPosition {
	index  int
	offset int
}

fn prompt_width(r rune) int {
	return if r > 0xffff { 2 } else { 1 }
}

fn prompt_units(text string) int {
	mut n := 0
	for r in text.runes() { n += prompt_width(r) }
	return n
}

fn prompt_bounds(points []rune, spans []PromptSpan) !map[int]PromptPosition {
	mut boundaries := []int{cap: points.len + 1}
	boundaries << 0
	for i, p in points {
		if p > 0xffff { boundaries << -1 }
		boundaries << i + 1
	}
	mut previous := 0
	mut chips := map[int]PromptPosition{}
	for i, span in spans {
		valid := span.at >= 0 && span.end >= 0 && span.at < boundaries.len && span.end < boundaries.len
			&& boundaries[span.at] >= 0 && boundaries[span.end] >= 0
		if !contracts.prompt_chip(previous, span.at, span.end, boundaries.len - 1, valid) {
			return error(prompt_invalid)
		}
		chips[boundaries[span.at]] = PromptPosition{i, boundaries[span.end]}
		previous = span.end
	}
	return chips
}

fn prompt_split(args string, spans []PromptSpan) ![]PromptArgument {
	points := args.runes()
	chips := prompt_bounds(points, spans)!
	mut parts := []PromptArgument{}
	mut word := []rune{}
	mut positions := []PromptPosition{}
	mut units := 0
	mut started := false
	mut quote := rune(0)
	mut opening := 0
	mut i := 0
	for i <= points.len {
		if i == points.len && quote != 0 {
			// Unmatched opening quote. Rescan the suffix as literal text.
			quote = 0
			word = [points[opening]]
			units = 1
			positions = []
			i = opening + 1
			continue
		}
		if i == points.len || (quote == 0 && i !in chips && plugin_space(points[i])) {
			if started {
				if parts.len >= 1024 { return error(prompt_invalid) }
				parts << PromptArgument{word.string(), units, positions}
				word = []
				positions = []
				units = 0
				started = false
			}
			i++
			continue
		}
		if chip := chips[i] {
			positions << PromptPosition{chip.index, units}
			for p in points[i..chip.offset] {
				word << p
				units += prompt_width(p)
			}
			started = true
			i = chip.offset
			continue
		}
		mut p := points[i]
		if quote != 0 && p == quote {
			quote = 0
		} else if !started && p in [34, 39] {
			quote = p
			opening = i
			started = true
		} else {
			if quote != 0 && p == 92 && i + 1 < points.len && points[i + 1] == quote && i + 1 !in chips {
				p = quote
				i++
			}
			word << p
			units += prompt_width(p)
			started = true
		}
		i++
	}
	return parts
}

struct PromptMarker {
	next     int
	position int
	length   int
	fallback ?string
}

// Saturate at the first position beyond the argument limit. A very long
// decimal can never wrap around and select a different argument.
fn prompt_decimal(src string, at int) (int, int) {
	mut i := at
	mut n := 0
	for i < src.len && src[i].is_digit() {
		if n < 1025 { n = n * 10 + int(src[i] - 48) }
		i++
	}
	return if n > 1025 { 1025 } else { n }, i
}

fn prompt_marker(src string, at int, last_brace int) ?PromptMarker {
	mut i := at + 1
	if i >= src.len { return none }
	braced := src[i] == 123
	if braced { i++ }
	if i >= src.len { return none }
	mut position := 0
	mut length := -1
	if src[i] == 64 {
		i++
		if braced && i + 1 < src.len && src[i] == 58 && src[i + 1].is_digit() {
			position, i = prompt_decimal(src, i + 1)
			if i + 1 < src.len && src[i] == 58 && src[i + 1].is_digit() {
				length, i = prompt_decimal(src, i + 1)
				if length > 1024 { length = 1024 }
			}
			if i >= src.len || src[i] != 125 { return none }
			return PromptMarker{ next: i + 1, position: position, length: length }
		}
	} else if i + 9 <= src.len && src[i..i + 9] == 'ARGUMENTS' {
		i += 9
	} else if src[i].is_digit() {
		position, i = prompt_decimal(src, i)
		length = if position == 0 { 0 } else { 1 }
	} else {
		return none
	}
	if !braced { return PromptMarker{ next: i, position: position, length: length } }
	if i + 2 > last_brace || src[i..i + 2] != ':-' { return none }
	mut close := i + 2
	for close < last_brace && src[close] != 125 { close++ }
	return PromptMarker{ next: close + 1, position: position, length: length, fallback: src[i + 2..close] }
}

struct PromptWriter {
mut:
	buf   strings.Builder
	units int
	used  []bool
	spans []int
}

fn (mut b PromptWriter) put(text string, units int) ! {
	next := contracts.prompt_fill_size(b.units, units)
	if next < 0 { return error(prompt_invalid) }
	b.units = next
	b.buf.write_string(text)
}

fn (mut b PromptWriter) emit(index int, part PromptArgument) ! {
	if !b.used[index] {
		for chip in part.chips { b.spans[chip.index] = b.units + chip.offset }
	}
	b.used[index] = true
	b.put(part.text, part.units)!
}

// Only the original template is scanned. Arguments, chip text and defaults
// cannot introduce another expansion. Each chip lands at the first use.
pub fn fill_prompt(body string, args string, spans []PromptSpan) !PromptFill {
	if body.len > 65536 || args.len > 65536 || spans.len > 256 || !utf8.validate_str(body)
		|| !utf8.validate_str(args) || body.contains_u8(0) || args.contains_u8(0) {
		return error(prompt_invalid)
	}
	parts := prompt_split(args, spans)!
	mut b := PromptWriter{
		buf:   strings.new_builder(body.len + args.len)
		used:  []bool{len: parts.len}
		spans: []int{len: spans.len, init: -1}
	}
	last_brace := body.last_index('}') or { -1 }
	mut i := 0
	mut last := 0
	for i < body.len {
		if body[i] != 36 {
			i++
			continue
		}
		marker := prompt_marker(body, i, last_brace) or {
			i++
			continue
		}
		literal := body[last..i]
		b.put(literal, prompt_units(literal))!
		i = marker.next
		last = i
		first, end := contracts.prompt_slice(parts.len, marker.position, marker.length)
		if fallback := marker.fallback {
			if first == end || (end == first + 1 && parts[first].text == '') {
				b.put(fallback, prompt_units(fallback))!
				if first < end { b.used[first] = true }
				continue
			}
		}
		for j in first .. end {
			if j > first { b.put(' ', 1)! }
			b.emit(j, parts[j])!
		}
	}
	b.put(body[last..], prompt_units(body[last..]))!
	mut unused := false
	for j, part in parts {
		if b.used[j] { continue }
		b.put(if unused { ' ' } else { '\n' }, 1)!
		b.emit(j, part)!
		unused = true
	}
	if b.spans.any(it < 0) { return error(prompt_invalid) }
	return PromptFill{b.buf.str(), b.spans}
}
