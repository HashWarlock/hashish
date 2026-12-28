module chord

// Chord's link text tuples, ported from packages/chord/src/link/text.ts.
// See docs/vroom/PI-LICENSE. Keep bytes distinct from the JSON values that
// refer to them, including when a single segment contains newlines or NUL.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { encode, parse_json }
import json2

pub const link_protocol = 5
const max_link_bytes = 4_194_304
const max_link_items = 65_536

pub struct LinkFrame {
pub:
	tuple    []json2.Any
	segments [][]u8
}

// Validate the wire before allocating a tree. A hostile peer cannot use
// deep stacks, long runs of tiny arrays or a duplicate escaped key to
// smuggle a second identity or carrier through the JSON decoder.
fn link_parse(data []u8) !json2.Any {
	if data.len == 0 || data.len > max_link_bytes { return error('Invalid link JSON size') }
	text := data.bytestr()
	if !utf8.validate_str(text) { return error('Invalid link UTF-8') }
	mut quoted := false
	mut escaped := false
	mut depth := 0
	mut members := 0
	mut separators := 0
	for c in data {
		if c < 32 && (quoted || c !in [`\t`, `\r`, `\n`]) { return error('Invalid link character') }
		if escaped {
			escaped = false
		} else if c == `"` {
			quoted = !quoted
		} else if quoted {
			escaped = c == `\\`
		} else if c in [`[`, `{`] {
			depth++
			separators++
			if depth > 64 { return error('Link JSON nesting limit') }
		} else if c in [`]`, `}`] {
			depth--
			if depth < 0 { return error('Invalid link JSON') }
		} else if c == `:` {
			members++
		} else if c == `,` {
			separators++
		}
		if separators > max_link_items * 2 || members > max_link_items {
			return error('Link JSON item limit')
		}
	}
	if quoted || depth != 0 { return error('Invalid link JSON') }
	value := parse_json(text) or { return error('Malformed link JSON') }
	if link_check_json(value)! != members { return error('Duplicate link key') }
	return value
}

// Share the exact bounded decoder with the host bridge and relay.
// These envelopes carry individual messages, without a Chord tuple.
pub fn read_link_json(data []u8) !json2.Any {
	return link_parse(data)!
}

struct LinkSize {
mut:
	items int
	keys  int
}

fn (mut size LinkSize) count(value json2.Any) ! {
	size.items++
	if size.items > max_link_items { return error('Link JSON item limit') }
	match value {
		map[string]json2.Any {
			size.keys += value.len
			for _, item in value { size.count(item)! }
		}
		[]json2.Any {
			for item in value { size.count(item)! }
		}
		else {}
	}
}

fn link_check_json(value json2.Any) !int {
	json_budget(value, 0, max_link_bytes)!
	mut size := LinkSize{}
	size.count(value)!
	return size.keys
}

fn link_json(value json2.Any) !string {
	link_check_json(value)!
	text := encode(value)
	if text.len > max_link_bytes { return error('Link JSON byte limit') }
	return text
}

fn link_body(tuple []json2.Any) ![]json2.Any {
	if tuple.len == 0 || tuple[0] !is string { return error('Missing link kind') }
	if tuple[0].str() != '@' {
		if !contracts.link_origin(tuple[0].str(), false) { return error('Missing link origin') }
		return tuple
	}
	if tuple.len != 3 || !link_integer(tuple[1], 1) || tuple[2] !is []json2.Any {
		return error('Invalid link origin')
	}
	fields := tuple[2].as_array()
	if fields.len == 0 || fields[0] !is string || fields[0].str() == '@'
		|| !contracts.link_origin(fields[0].str(), true) {
		return error('Unexpected link origin')
	}
	return fields
}

// Present and empty differs from absent. Even [] marks a byte-bearing
// payload and the text codec appends its newline.
fn link_lengths(fields []json2.Any) ?json2.Any {
	if fields[0].str() == 'c' && fields.len >= 6 && fields[5] !is json2.Null { return fields[5] }
	if fields[0].str() == 'r' && fields.len == 4 { return fields[3] }
	return none
}

pub fn decode_text(data []u8) !LinkFrame {
	if data.len > max_link_bytes { return error('Link frame too large') }
	line := data.index(`\n`)
	end := if line < 0 { data.len } else { line }
	value := link_parse(data[..end])!
	if value !is []json2.Any { return error('Expected link tuple') }
	tuple := value.as_array()
	fields := link_body(tuple)!
	mut offset := if line < 0 { end } else { end + 1 }
	mut segments := [][]u8{}
	if lengths := link_lengths(fields) {
		if lengths !is []json2.Any { return error('Expected segment lengths') }
		for size in lengths.as_array() {
			if !link_integer(size, 0) || !contracts.link_segment(offset, data.len, size.i64()) {
				return error('Invalid link segment length')
			}
			next := offset + size.int()
			segments << data[offset..next].clone()
			offset = next
		}
	}
	if offset != data.len { return error('Unexpected link segment bytes') }
	frame := LinkFrame{tuple, segments}
	validate_frame(frame)!
	return frame
}

pub fn encode_text(frame LinkFrame) ![]u8 {
	validate_frame(frame)!
	text := link_json(json2.Any(frame.tuple))!
	mut out := text.bytes()
	if _ := link_lengths(link_body(frame.tuple)!) {
		if out.len == max_link_bytes { return error('Link frame too large') }
		out << `\n`
		for segment in frame.segments {
			if segment.len > max_link_bytes - out.len { return error('Link frame too large') }
			out << segment
		}
	}
	return out
}

// describe_message returns the tuple without its byte suffix. Like Pi's
// describeMessage it can contain private JSON. Never include it in telemetry.
pub fn describe_message(frame LinkFrame) !string {
	validate_frame(frame)!
	return link_json(json2.Any(frame.tuple))
}
