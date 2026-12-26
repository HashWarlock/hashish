module engine

import encoding.base64
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field }
import hashish.internal.schema { schema_integer }
import json2

// One partial frame per link. Discard it with that link on replacement.
// Append chunks linearly, including when a large page spans many polls.
struct FollowLines {
mut:
	pending []u8
}

fn (mut lines FollowLines) receive(chunk string) ![][]u8 {
	mut frames := [][]u8{}
	mut start := 0
	for pos := 0; pos <= chunk.len; pos++ {
		if pos != chunk.len && chunk[pos] != `\n` { continue }
		if !contracts.follow_buffer(lines.pending.len, pos - start) {
			return error('Oversized Vroom frame')
		}
		lines.pending << chunk[start..pos].bytes()
		if pos == chunk.len { break }
		start = pos + 1
		raw := lines.pending.bytestr().trim_string_right('\r')
		lines.pending.clear()
		if raw.len < 1 || raw.len > 5_592_408 { return error('Invalid Vroom frame length') }
		data := base64.decode_strict(raw)!
		if data.len > 4_194_304 || base64.encode(data) != raw {
			return error('Invalid Vroom frame')
		}
		frames << data
	}
	return frames
}

fn follow_hold(cursor int) chord.LinkFrame {
	part := json2.Any([json2.Any(0), json2.Any({'since': json2.Any(cursor)})])
	target := json2.Any([json2.Any('hashish'), json2.Any(map[string]json2.Any{})])
	return chord.LinkFrame{
		tuple: [json2.Any('H'), json2.Any(1), json2.Any(watch_type), json2.Any(1),
			json2.Any(watch_version), part, target]
	}
}

// LinkChannel has checked the complete Chord schema. Narrow it to the
// uncompressed watch binding, with exactly one root replacement per delta.
fn follow_page(frame chord.LinkFrame, initial bool) !map[string]json2.Any {
	f := frame.tuple
	if frame.segments.len != 0 || f.len != 2 || f[0].str() !in ['b', 's'] {
		return error('Unexpected Vroom frame')
	}
	records := f[1].as_array()
	if records.len != 1 { return error('Unexpected Vroom batch') }
	record := records[0].as_array()
	binding := f[0].str() == 'b'
	fresh := if binding { record[1].as_array().len } else { 0 }
	members := record[if binding { 2 } else { 1 }].as_array()
	if members.len != 1 { return error('Unexpected Vroom members') }
	member := members[0].as_array()
	part := member[1].as_array()
	if !contracts.follow_member(initial, f[0].str(), records.len, record[0].i64(), record.len,
		fresh, members.len, member[0].i64(), part[0].i64()) {
		return error('Invalid Vroom hold')
	}
	if initial {
		if part[1] !is map[string]json2.Any { return error('Invalid Vroom snapshot') }
		return part[1].as_map()
	}
	if part[1] !is []json2.Any { return error('Missing Vroom delta') }
	ops := part[1].as_array()
	if ops.len != 1 || ops[0] !is []json2.Any { return error('Invalid Vroom delta') }
	op := ops[0].as_array()
	if op.len != 2 || op[0] !is string || op[0].str() != 'r' || op[1] !is map[string]json2.Any {
		return error('Invalid Vroom replacement')
	}
	return op[1].as_map()
}

fn (mut host FollowHost) deliver(sender u64, frame chord.LinkFrame) ! {
	if !contracts.connection_callback(host.active, sender) { return }
	page := follow_page(frame, host.initial)!
	through := watch_page_end(host.room, host.source.product, host.cursor, host.initial, page)!
	advertised, outside := schema_integer(field(page, 'revision'))
	action := contracts.follow_offer(host.cursor, through, advertised, host.initial, host.delivered)
	if outside != 0 || action < 0 { return error('Invalid Vroom revision') }
	if action == 1 {
		line := encode(json2.Any({
			'id':       json2.Any(host.room)
			'since':    host.cursor
			'revision': through
			'count':    through - host.cursor
		})) + '\n'
		written := host.emit(line)
		ack, next := contracts.follow_commit(host.active, sender, host.cursor, through, line.len, written)
		if !ack { return error('Vroom summary output failed') }
		host.cursor = next
		host.delivered = true
	}
	host.initial = false
	host.failures = 0
}
