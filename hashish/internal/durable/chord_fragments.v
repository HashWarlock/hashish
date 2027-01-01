module durable

// Only a locally derived turn can cross the raw commit size limit. Split its
// encoded packet at byte boundaries (even within UTF-8), retain each Chord
// receipt, and check the entire reassembled byte string on read.
import encoding.base64
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, sha, str_field, valid_digest }
import json2

const store_piece = 737280
const store_packet_limit = recovery_max_bytes + 4096

fn store_fragments(raw string) ![]json2.Any {
	if raw.len <= 1048571 || raw.len > store_packet_limit { return error(store_invalid) }
	id := sha(raw)
	mut parts := []json2.Any{}
	for offset := 0; offset < raw.len; offset += store_piece {
		end := int_min(offset + store_piece, raw.len)
		parts << json2.Any({
			'fragment': json2.Any(id)
			'total':    raw.len
			'offset':   offset
			'body':     base64.encode_str(raw[offset..end])
		})
	}
	return parts
}

struct StoreFragments {
mut:
	id    string
	total int
	bytes []u8
}

// Empty means a verified prefix. A normal packet, another series or EOF
// inside that prefix is a damaged store. Never return the previous head.
fn (mut f StoreFragments) accept(part map[string]json2.Any, eligible bool) !map[string]json2.Any {
	if 'fragment' !in part {
		if f.bytes.len > 0 || part.len == 0 { return error(store_invalid) }
		return part
	}
	id := str_field(part, 'fragment')
	if !eligible || part.len != 4 || !valid_digest(id) || !jsonl_integer(part, 'total', 1)
		|| !jsonl_integer(part, 'offset', 0) { return error(store_invalid) }
	total := field(part, 'total').i64()
	offset := field(part, 'offset').i64()
	body := str_field(part, 'body')
	if total > store_packet_limit || offset >= total || body.len > 983040 { return error(store_invalid) }
	chunk := base64.decode_strict(body) or { return error(store_invalid) }
	if base64.encode(chunk) != body { return error(store_invalid) }
	same := f.bytes.len == 0 || (f.id == id && f.total == total)
	action := contracts.store_fragment(int(total), f.bytes.len, int(offset), chunk.len, same)
	if action == 0 { return error(store_invalid) }
	f.id = id
	f.total = int(total)
	f.bytes << chunk
	if action == 1 { return map[string]json2.Any{} }
	raw := f.bytes.bytestr()
	if sha(raw) != id { return error(store_invalid) }
	members := json_members_bounded(raw, false, store_packet_limit)!
	value := parse_json(raw)!
	mut budget := JsonlBudget{ bytes: store_packet_limit }
	if value !is map[string]json2.Any || !budget.accepts(value, 0) || budget.members != members
		|| encode(value) != raw || 'commits' !in value.as_map() || 'fragment' in value.as_map() {
		return error(store_invalid)
	}
	f.bytes = []
	f.total = 0
	f.id = ''
	return value.as_map()
}
