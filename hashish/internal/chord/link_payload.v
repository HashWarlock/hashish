module chord

// Owned Chord method values, ported from packages/chord/src/link/values.ts.
// MIT, see docs/vroom/PI-LICENSE. Only method schemas with byte leaves
// reserve $bytes. Ordinary JSON and payloads with zero segments differ.
import hashish.internal.contracts
import json2

pub type Payload = []Payload | []u8 | bool | f64 | i64 | int | json2.Null | map[string]Payload | string | u64

pub struct PayloadPart {
pub:
	value    json2.Any
	segments [][]u8
	marked   bool
}

const payload_key = '\$bytes'
const invalid_payload = 'Invalid Chord method payload'

struct PayloadEncoder {
	marked bool
mut:
	items    int
	size     int
	segments [][]u8
}

// Bound recursion, work and the total raw bytes before preparing a frame.
// JSON escaping and metadata are checked again by the selected link codec.
fn (mut enc PayloadEncoder) add(n int) ! {
	if !contracts.payload_fits(enc.size, n, max_link_bytes) { return error(invalid_payload) }
	enc.size += n
}

fn (mut enc PayloadEncoder) write(item Payload, depth int) !json2.Any {
	if depth > 64 || enc.items >= max_link_items { return error(invalid_payload) }
	enc.items++
	match item {
		[]u8 {
			if !contracts.payload_origin(enc.marked, false, true) { return error(invalid_payload) }
			enc.add(item.len)!
			index := enc.segments.len
			enc.segments << item
			return json2.Any({payload_key: json2.Any(index)})
		}
		[]Payload {
			if item.len > max_link_items - enc.items { return error(invalid_payload) }
			mut rows := []json2.Any{cap: item.len}
			for child in item { rows << enc.write(child, depth + 1)! }
			return json2.Any(rows)
		}
		map[string]Payload {
			if item.len > max_link_items - enc.items ||
				!contracts.payload_origin(enc.marked, payload_key in item, false) {
				return error(invalid_payload)
			}
			mut row := map[string]json2.Any{}
			for key, child in item {
				enc.add(key.len)!
				row[key] = enc.write(child, depth + 1)!
			}
			return json2.Any(row)
		}
		string {
			enc.add(item.len)!
			return json2.Any(item)
		}
		bool { return json2.Any(item) }
		f64 { return json2.Any(item) }
		i64 { return json2.Any(item) }
		int { return json2.Any(item) }
		u64 { return json2.Any(item) }
		json2.Null { return json2.Any(json2.null) }
	}
}

pub fn payload_part(value Payload, marked bool) !PayloadPart {
	mut enc := PayloadEncoder{marked: marked}
	data := enc.write(value, 0)!
	link_check_json(data)!
	return PayloadPart{data, enc.segments, marked}
}

fn (p PayloadPart) read(node json2.Any) !Payload {
	match node {
		[]json2.Any {
			mut rows := []Payload{cap: node.len}
			for child in node { rows << p.read(child)! }
			return Payload(rows)
		}
		map[string]json2.Any {
			if p.marked && payload_key in node {
				index := node[payload_key] or { return error(invalid_payload) }
				integer := link_integer(index, 0)
				n := if integer { index.i64() } else { i64(-1) }
				if contracts.payload_leaf(p.marked, true, node.len, integer, n, p.segments.len) != 1 {
					return error(invalid_payload)
				}
				// Like Pi, repeated references share the decoded segment.
				// Never allocate a fresh copy for each reference.
				return Payload(p.segments[int(n)])
			}
			mut fields := map[string]Payload{}
			for key, child in node { fields[key] = p.read(child)! }
			return Payload(fields)
		}
		string { return Payload(node) }
		bool { return Payload(node) }
		json2.Null { return Payload(json2.null) }
		f32, f64 { return Payload(node.f64()) }
		u64 { return Payload(node) }
		int { return Payload(node) }
		i8, i16, i32, i64, u8, u16, u32 { return Payload(node.i64()) }
		else { return error(invalid_payload) }
	}
}

// Call only at the endpoint, after grant and schema checks. Link codecs
// and intermediaries keep the segment table and JSON separate.
pub fn (p PayloadPart) resolve() !Payload {
	if p.segments.len > max_link_items || (!p.marked && p.segments.len != 0) {
		return error(invalid_payload)
	}
	mut bytes := 0
	for item in p.segments {
		if !contracts.payload_fits(bytes, item.len, max_link_bytes) { return error(invalid_payload) }
		bytes += item.len
	}
	link_check_json(p.value)!
	return p.read(p.value)
}
