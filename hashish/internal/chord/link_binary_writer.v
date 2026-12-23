module chord

import encoding.base64
import encoding.hex
import json2

struct BinaryWriter {
mut:
	data       []u8
	items_left int = max_link_items
}

fn (mut w BinaryWriter) byte(value u8) ! {
	if w.data.len >= max_link_bytes {
		return error('Binary link message too large')
	}
	w.data << value
}

fn (mut w BinaryWriter) raw(bytes []u8) ! {
	if bytes.len > max_link_bytes - w.data.len {
		return error('Binary link message too large')
	}
	w.data << bytes
}

fn (mut w BinaryWriter) varint(value i64) ! {
	if value < 0 || value > binary_max_integer {
		return error('Invalid binary link integer')
	}
	mut rest := value
	for rest >= 128 {
		w.byte(u8(rest & 127) | 0x80)!
		rest >>= 7
	}
	w.byte(u8(rest))!
}

fn (mut w BinaryWriter) count(length int) ! {
	w.packed_count(length, 1, 0)!
}

fn (mut w BinaryWriter) packed_count(length int, scale int, flags int) ! {
	if length > w.items_left {
		return error('Too many binary link items')
	}
	w.items_left -= length
	w.varint(i64(length) * scale + flags)!
}

fn (mut w BinaryWriter) uuid(value string) ! {
	bytes := hex.decode(value.replace('-', '')) or { return error('Invalid binary link UUID') }
	w.raw(bytes)!
}

// Pi reserves a five-byte length slot at 4096 UTF-16 units, including
// JSON quotes and escapes. The length encoded in that slot counts UTF-8 bytes.
fn binary_long(value string) bool {
	if value.len < 4096 {
		return false
	}
	mut units := 0
	mut i := 0
	for i < value.len && units < 4096 {
		width := utf8_char_len(value[i])
		units += if width == 4 { 2 } else { 1 }
		i += width
	}
	return units >= 4096
}

fn (mut w BinaryWriter) text(value string, scale int) ! {
	if value.len > max_link_bytes - w.data.len {
		return error('Binary link message too large')
	}
	mut length := value.len * scale
	if binary_long(value) {
		for _ in 0 .. 4 {
			w.byte(u8(length & 127) | 0x80)!
			length >>= 7
		}
		w.byte(u8(length))!
	} else {
		w.varint(length)!
	}
	w.raw(value.bytes())!
}

fn (mut w BinaryWriter) json(value json2.Any) ! {
	w.text(link_json(value)!, 1)!
}

fn (mut w BinaryWriter) part(value json2.Any) ! {
	fields := value.as_array()
	if fields[0].i64() == 0 {
		w.text(link_json(fields[1])!, 2)!
		return
	}
	bytes := base64.decode_strict(fields[1].str()) or {
		return error('Invalid binary link part')
	}
	w.varint(i64(bytes.len) * 2 + 1)!
	w.raw(bytes)!
}

fn (mut w BinaryWriter) payload(fields []json2.Any, start int, segments [][]u8) ! {
	if !binary_present(fields, start) {
		w.varint(0)!
		return
	}
	present := binary_present(fields, start + 1)
	w.varint(if present { i64(3) } else { i64(1) })!
	w.part(fields[start])!
	if present {
		w.count(segments.len)!
		for segment in segments {
			w.varint(segment.len)!
		}
		for segment in segments {
			w.raw(segment)!
		}
	}
}

fn (mut w BinaryWriter) indexes(values []json2.Any) ! {
	w.count(values.len)!
	for value in values {
		w.varint(value.i64())!
	}
}

fn (mut w BinaryWriter) hold(fields []json2.Any) ! {
	w.varint(fields[1].i64())!
	w.text(fields[2].str(), 1)!
	w.varint(fields[3].i64())!
	fingerprint := hex.decode(fields[4].str()) or {
		return error('Invalid binary link fingerprint')
	}
	w.raw(fingerprint)!
	w.part(fields[5])!
	target := fields[6].as_array()
	w.text(target[0].str(), 1)!
	w.json(target[1])!
	// Field 11 (trace) travels in the message header.
	mut flags := u8(0)
	for bit, index in [7, 8, 9, 10, 12, 13] {
		if binary_present(fields, index) {
			flags |= u8(1 << bit)
		}
	}
	w.byte(flags)!
	if flags & 1 != 0 {
		w.json(fields[7])!
	}
	if flags & 2 != 0 {
		w.uuid(fields[8].str())!
	}
	if flags & 4 != 0 {
		chain := fields[9].as_array()
		w.count(chain.len)!
		for id in chain {
			w.uuid(id.str())!
		}
	}
	if flags & 8 != 0 {
		w.varint(fields[10].i64())!
	}
	if flags & 16 != 0 {
		follows := fields[12].as_array()
		w.indexes(follows[0].as_array())!
		w.varint(follows[1].i64())!
	}
}

fn binary_list(fields []json2.Any, index int) []json2.Any {
	if index < fields.len {
		return fields[index].as_array()
	}
	return []
}

fn (mut w BinaryWriter) holds(entries []json2.Any, bound bool) ! {
	w.count(entries.len)!
	member_at := if bound { 2 } else { 1 }
	for item in entries {
		entry := item.as_array()
		w.varint(entry[0].i64())!
		if bound {
			w.indexes(entry[1].as_array())!
		}
		members := entry[member_at].as_array()
		w.count(members.len)!
		for member in members {
			pair := member.as_array()
			w.varint(pair[0].i64())!
			w.part(pair[1])!
		}
		failed := binary_list(entry, member_at + 1)
		// Bound snapshots reserve one suffix bit for a follow set number.
		// State changes reserve two for retirement and fresh-member lists.
		retired := if bound { []json2.Any{} } else { binary_list(entry, 3) }
		fresh := if bound { []json2.Any{} } else { binary_list(entry, 4) }
		follows := bound && entry.len > 4
		flags := int(follows || retired.len > 0) + 2 * int(fresh.len > 0)
		w.packed_count(failed.len, if bound { 2 } else { 4 }, flags)!
		for failure in failed {
			pair := failure.as_array()
			w.varint(pair[0].i64())!
			w.json(pair[1])!
		}
		if follows {
			w.varint(entry[4].i64())!
		}
		if retired.len > 0 {
			w.indexes(retired)!
		}
		if fresh.len > 0 {
			w.count(fresh.len)!
			for member in fresh {
				pair := member.as_array()
				w.varint(pair[0].i64())!
				w.varint(pair[1].i64())!
			}
		}
	}
}
