module chord

// Shared boundary for text and binary links. The schema in Chord's
// packages/chord/src/link/message.ts describes the decoded envelope.
// This also verifies tuple arities, explicit codec tags and byte lengths.
// No envelope, including a hold principal, establishes authorization.
import encoding.base64
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import json2

fn link_integer(value json2.Any, minimum int) bool {
	match value {
		int, i8, i16, i32, i64, u8, u16, u32, u64, f32, f64 {
			n := value.f64()
			return n >= minimum && n <= 9007199254740991.0 && n == f64(i64(n))
		}
		else { return false }
	}
}

fn link_incarnation(value json2.Any) bool {
	if value !is string || value.str().len != 36 { return false }
	for i, c in value.str() {
		if i in [8, 13, 18, 23] {
			if c != `-` { return false }
		} else if !c.is_digit() && (c < `a` || c > `f`) {
			return false
		}
	}
	return true
}

fn link_name(value json2.Any) bool {
	return value is string && value.str().len <= 1024 && value.str().runes().len <= 256
}

fn link_trace(value json2.Any) bool {
	if value !is map[string]json2.Any || value.as_map().len > 8 { return false }
	for key, item in value.as_map() {
		if item !is string || item.str().len > 256 || key.len > 256 { return false }
		printable := key.bytes().all(it >= 33 && it <= 126) && item.str().bytes().all(it >= 32 && it <= 126)
		if !contracts.link_carrier(value.as_map().len, key.len, item.str().len, printable) { return false }
	}
	return true
}

fn link_indices(value json2.Any) bool {
	if value !is []json2.Any { return false }
	for entry in value.as_array() {
		if !link_integer(entry, 0) { return false }
	}
	return true
}

fn link_part(raw json2.Any) bool {
	if raw !is []json2.Any { return false }
	value := raw.as_array()
	if value.len != 2 || !link_integer(value[0], 0) { return false }
	if value[0].i64() == 0 { return true }
	if value[0].i64() != 1 || value[1] !is string { return false }
	data := value[1].str()
	payload := base64.decode_strict(data) or { return false }
	return base64.encode(payload) == data
}

fn link_wire_error(raw json2.Any) bool {
	if raw !is map[string]json2.Any { return false }
	value := raw.as_map()
	match str_field(value, 'kind') {
		'chord' { return value.len == 2 && 'error' in value }
		'plugin' {
			return (value.len == 3 || (value.len == 4 && 'details' in value))
				&& field(value, 'code') is string && field(value, 'message') is string
		}
		else { return false }
	}
}

enum LinkPairs {
	parts
	failures
	fresh
}

fn link_pairs(value json2.Any, kind LinkPairs) bool {
	if value !is []json2.Any { return false }
	for raw in value.as_array() {
		if raw !is []json2.Any { return false }
		pair := raw.as_array()
		if pair.len != 2 || !link_integer(pair[0], 0) { return false }
		valid := match kind {
			.parts { link_part(pair[1]) }
			.failures { link_wire_error(pair[1]) }
			.fresh { link_integer(pair[1], 0) }
		}
		if !valid { return false }
	}
	return true
}

fn link_batch(value json2.Any, bound bool) bool {
	if value !is []json2.Any { return false }
	for raw in value.as_array() {
		if raw !is []json2.Any { return false }
		entry := raw.as_array()
		if entry.len < 2 || entry.len > 5 || !link_integer(entry[0], 0) {
			return false
		}
		if bound {
			if entry.len < 3 || !link_indices(entry[1]) || !link_pairs(entry[2], .parts)
				|| (entry.len > 3 && !link_pairs(entry[3], .failures))
				|| (entry.len > 4 && !link_integer(entry[4], 0)) {
				return false
			}
		} else if !link_pairs(entry[1], .parts) || (entry.len > 2 && !link_pairs(entry[2], .failures))
			|| (entry.len > 3 && !link_indices(entry[3]))
			|| (entry.len > 4 && !link_pairs(entry[4], .fresh)) {
			return false
		}
	}
	return true
}

fn link_events(value json2.Any) bool {
	if value !is []json2.Any { return false }
	for raw in value.as_array() {
		if raw !is []json2.Any { return false }
		entry := raw.as_array()
		if entry.len != 4 || !link_integer(entry[0], 0)
			|| !link_integer(entry[1], 0) || !link_integer(entry[2], 0)
			|| !link_part(entry[3]) {
			return false
		}
	}
	return true
}

fn link_hold(f []json2.Any) bool {
	if f.len < 7 || f.len > 14 || !link_integer(f[1], 0) || !link_name(f[2])
		|| !link_integer(f[3], 1) || f[4] !is string || f[4].str().len != 16
		|| !f[4].str().bytes().all(it.is_digit() || (it >= `a` && it <= `f`))
		|| !link_part(f[5]) || f[6] !is []json2.Any {
		return false
	}
	target := f[6].as_array()
	if target.len != 2 || !link_name(target[0]) { return false }
	for i in 7 .. f.len {
		value := f[i]
		if value is json2.Null { continue }
		match i {
			7 {
				if value !is map[string]json2.Any || field(value.as_map(), 'kind') !is string {
					return false
				}
			}
			8 {
				if !link_incarnation(value) { return false }
			}
			9 {
				if value !is []json2.Any || value.as_array().len > 32 { return false }
				for item in value.as_array() {
					if !link_incarnation(item) { return false }
				}
			}
			10 {
				if !link_integer(value, 0) { return false }
			}
			11 {
				if !link_trace(value) { return false }
			}
			12 {
				if value !is []json2.Any || value.as_array().len != 2 || !link_indices(value.as_array()[0])
					|| !link_integer(value.as_array()[1], 0) {
					return false
				}
			}
			13 {
				if value !is bool || !value.bool() { return false }
			}
			else { return false }
		}
	}
	return true
}

fn link_call(f []json2.Any) bool {
	if f.len < 4 || f.len > 8 || !link_integer(f[1], 0) || !link_integer(f[2], 0)
		|| !link_integer(f[3], 0) {
		return false
	}
	if f.len < 7 {
		return f.len == 4 || (link_part(f[4]) && (f.len == 5 || link_indices(f[5])))
	}
	// Only calls with a trace or the old-work flag have null placeholders.
	if f[4] is json2.Null {
		if f[5] !is json2.Null { return false }
	} else if !link_part(f[4]) || (f[5] !is json2.Null && !link_indices(f[5])) {
		return false
	}
	return (f[6] is json2.Null || link_trace(f[6])) && (f.len < 8 || (f[7] is bool && f[7].bool()))
}

fn link_shape(f []json2.Any) bool {
	return match f[0].str() {
		'h' {
			f.len in [3, 4] && link_integer(f[1], 0) && link_incarnation(f[2])
				&& (f.len == 3 || link_integer(f[3], 1))
		}
		'H' { link_hold(f) }
		'R', 'x', 'l' { f.len == 2 && link_integer(f[1], 0) }
		'F' { f.len == 4 && link_integer(f[1], 0) && link_indices(f[2]) && link_integer(f[3], 0) }
		'c' { link_call(f) }
		'b', 's' { f.len == 2 && link_batch(f[1], f[0].str() == 'b') }
		'f' {
			f.len in [4, 5] && link_integer(f[1], 0) && f[2] is string
				&& f[2].str() in ['t', 'b', 'w', 'd'] && link_wire_error(f[3])
				&& (f.len == 4 || link_integer(f[4], 0))
		}
		'r' {
			f.len >= 2 && f.len <= 4 && link_integer(f[1], 0)
				&& (f.len == 2 || link_part(f[2])) && (f.len < 4 || link_indices(f[3]))
		}
		'e', 'g' { f.len == 3 && link_integer(f[1], 0) && link_wire_error(f[2]) }
		'T' { f.len == 3 && link_integer(f[1], 0) && link_integer(f[2], 1) && f[2].i64() <= 16 }
		'a' { f.len == 1 || (f.len == 2 && link_integer(f[1], 1)) }
		'V' { f.len == 2 }
		'E' { f.len == 2 && link_events(f[1]) }
		'C', 'p', 'P' { f.len == 1 }
		else { false }
	}
}

fn validate_frame(frame LinkFrame) ! {
	link_check_json(json2.Any(frame.tuple))!
	fields := link_body(frame.tuple)!
	if !link_shape(fields) { return error('Invalid Chord message') }
	mut lengths := []json2.Any{}
	if sizes := link_lengths(fields) { lengths = sizes.as_array() }
	if lengths.len != frame.segments.len { return error('Missing link segments') }
	mut total := 0
	for i, bytes in frame.segments {
		if lengths[i].i64() != bytes.len || bytes.len > max_link_bytes - total {
			return error('Invalid link segment size')
		}
		total += bytes.len
	}
}
