module chord

import encoding.base64
import encoding.hex
import encoding.utf8
import hashish.internal.contracts
import json2

struct BinaryReader {
	data []u8
mut:
	at       int
	size     LinkSize
	segments [][]u8
}

fn (mut r BinaryReader) byte() !u8 {
	if r.at >= r.data.len {
		return error('Truncated binary link message')
	}
	result := r.data[r.at]
	r.at++
	return result
}

// Accept padded lengths (including the five-byte long-text prefix), but
// no continuation or bits above Number.MAX_SAFE_INTEGER in byte eight.
fn (mut r BinaryReader) varint() !i64 {
	mut value := i64(0)
	for i in 0 .. 8 {
		b := r.byte()!
		if i == 7 && b > 15 {
			return error('Invalid binary link integer')
		}
		value |= i64(b & 127) << (i * 7)
		if b < 128 {
			return value
		}
	}
	return error('Invalid binary link integer')
}

fn (mut r BinaryReader) raw(length i64) ![]u8 {
	start := r.at
	if !contracts.link_segment(start, r.data.len, length) {
		return error('Truncated binary link field')
	}
	r.at += int(length)
	return r.data[start..r.at]
}

// Check both available bytes and aggregate item budget before any capacity
// allocation or narrowing of an untrusted 53-bit length.
fn (mut r BinaryReader) checked_count(n i64, minimum int) !int {
	if n > max_link_items - r.size.items || n > (r.data.len - r.at) / minimum {
		return error('Invalid binary link count')
	}
	r.size.items += int(n)
	return int(n)
}

fn (mut r BinaryReader) count(minimum int) !int {
	length := r.varint()!
	return r.checked_count(length, minimum)
}

fn (mut r BinaryReader) text() !string {
	length := r.varint()!
	value := r.raw(length)!.bytestr()
	if !utf8.validate_str(value) {
		return error('Invalid binary link UTF-8')
	}
	return value
}

fn (mut r BinaryReader) uuid() !string {
	value := hex.encode(r.raw(16)!)
	return value[..8] + '-' + value[8..12] + '-' + value[12..16] + '-' + value[16..20] + '-' +
		value[20..]
}

fn (mut r BinaryReader) json_bytes(length i64) !json2.Any {
	value := link_parse(r.raw(length)!)!
	r.size.count(value)!
	return value
}

fn (mut r BinaryReader) json() !json2.Any {
	length := r.varint()!
	return r.json_bytes(length)
}

fn (mut r BinaryReader) part() !json2.Any {
	prefix := r.varint()!
	if prefix & 1 != 0 {
		encoded := base64.encode(r.raw(prefix / 2)!)
		return json2.Any([json2.Any(1), json2.Any(encoded)])
	}
	value := r.json_bytes(prefix / 2)!
	return json2.Any([json2.Any(0), value])
}

fn (mut r BinaryReader) indexes() ![]json2.Any {
	count := r.count(1)!
	mut values := []json2.Any{cap: count}
	for _ in 0 .. count {
		values << json2.Any(r.varint()!)
	}
	return values
}

fn (mut r BinaryReader) payload(mut fields []json2.Any) ! {
	flags := r.varint()!
	if flags == 0 {
		return
	}
	if flags != 1 && flags != 3 {
		return error('Invalid binary link payload flags')
	}
	fields << r.part()!
	if flags == 1 {
		return
	}
	lengths := r.indexes()!
	// All lengths precede the segments. Check the entire table first so an
	// invalid final length cannot force partial copies or overflow a sum.
	mut end := r.at
	for length in lengths {
		if !contracts.link_segment(end, r.data.len, length.i64()) {
			return error('Truncated binary link segment')
		}
		end += int(length.i64())
	}
	if end != r.data.len {
		return error('Trailing binary link segment bytes')
	}
	for length in lengths {
		r.segments << r.raw(length.i64())!.clone()
	}
	fields << json2.Any(lengths)
}

fn binary_optional(mut fields []json2.Any, index int, value json2.Any) {
	for fields.len < index {
		fields << json2.Any(json2.null)
	}
	fields << value
}

fn (mut r BinaryReader) hold(mut fields []json2.Any, trace json2.Any) ! {
	fields << json2.Any(r.varint()!)
	fields << json2.Any(r.text()!)
	fields << json2.Any(r.varint()!)
	fields << json2.Any(hex.encode(r.raw(8)!))
	fields << r.part()!
	kind := r.text()!
	params := r.json()!
	fields << json2.Any([json2.Any(kind), params])
	flags := r.byte()!
	if flags > 63 {
		return error('Invalid binary link hold flags')
	}
	if flags & 1 != 0 {
		principal := r.json()!
		if principal is json2.Null {
			return error('Invalid binary link principal')
		}
		binary_optional(mut fields, 7, principal)
	}
	if flags & 2 != 0 {
		binary_optional(mut fields, 8, json2.Any(r.uuid()!))
	}
	if flags & 4 != 0 {
		count := r.count(16)!
		if count > 32 {
			return error('Invalid binary link chain')
		}
		mut chain := []json2.Any{cap: count}
		for _ in 0 .. count {
			chain << json2.Any(r.uuid()!)
		}
		binary_optional(mut fields, 9, json2.Any(chain))
	}
	if flags & 8 != 0 {
		binary_optional(mut fields, 10, json2.Any(r.varint()!))
	}
	if trace !is json2.Null {
		binary_optional(mut fields, 11, trace)
	}
	if flags & 16 != 0 {
		members := r.indexes()!
		set_id := r.varint()!
		binary_optional(mut fields, 12, json2.Any([json2.Any(members), json2.Any(set_id)]))
	}
	if flags & 32 != 0 {
		binary_optional(mut fields, 13, json2.Any(true))
	}
}

enum BinaryPair {
	member
	failed
	fresh
}

fn (mut r BinaryReader) pairs(count int, kind BinaryPair) ![]json2.Any {
	mut values := []json2.Any{cap: count}
	for _ in 0 .. count {
		member := r.varint()!
		value := match kind {
			.member { r.part()! }
			.failed { r.json()! }
			.fresh { json2.Any(r.varint()!) }
		}
		values << json2.Any([json2.Any(member), value])
	}
	return values
}

fn (mut r BinaryReader) holds(bound bool) ![]json2.Any {
	count := r.count(if bound { 4 } else { 3 })!
	mut entries := []json2.Any{cap: count}
	for _ in 0 .. count {
		mut entry := [json2.Any(r.varint()!)]
		if bound {
			entry << json2.Any(r.indexes()!)
		}
		member_count := r.count(2)!
		entry << json2.Any(r.pairs(member_count, .member)!)
		flags := r.varint()!
		failed_count := r.checked_count(flags / (if bound { 2 } else { 4 }), 2)!
		failed := r.pairs(failed_count, .failed)!
		if bound {
			follows := if flags & 1 != 0 { r.varint()! } else { i64(0) }
			if failed.len > 0 || follows > 0 {
				entry << json2.Any(failed)
			}
			if follows > 0 {
				entry << json2.Any(follows)
			}
		} else {
			retired := if flags & 1 != 0 { r.indexes()! } else { []json2.Any{} }
			fresh_count := if flags & 2 != 0 { r.count(2)! } else { 0 }
			fresh := r.pairs(fresh_count, .fresh)!
			if failed.len > 0 || retired.len > 0 || fresh.len > 0 {
				entry << json2.Any(failed)
			}
			if retired.len > 0 || fresh.len > 0 {
				entry << json2.Any(retired)
			}
			if fresh.len > 0 {
				entry << json2.Any(fresh)
			}
		}
		entries << json2.Any(entry)
	}
	return entries
}
