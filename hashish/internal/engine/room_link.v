module engine

import encoding.base64
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.nativeprocess
import hashish.internal.roomfs
import hashish.internal.schema { schema_integer }
import json2
import os
import rand
import time

// One read-only binding per local process. This is a Hashish contract on
// Chord's wire. Its version marker is independent of the session identity.
const watch_type = 'hashish.vroom.watch'
const watch_version = '8bb526bc07a20964'

struct RoomLink {
	source      MapSource
	room        string
	compression bool
mut:
	channel     chord.LinkChannel
	hold        i64
	bound       bool
	initial     bool
	outstanding bool
	cursor      int
	offered     int
	next_poll   i64
}

// The request is always constructed by the launcher. The peer can select
// a cursor but cannot name a second product, room, actor, method or tool.
fn (h Harness) link_read(host Host, access UserAccess, request map[string]json2.Any) !json2.Any {
	if h.broker.product_id != str_field(request, 'product') || host.user == '' {
		return error('Vroom link product changed')
	}
	skills := h.map_skills(host.actor, access.workflow_only)
	name := skills['vroom.read'] or { return error('Vroom link access denied') }
	args := {
		'id':    field(request, 'id')
		'since': field(request, 'since')
		'limit': json2.Any(16)
	}
	result := h.invoke(host, name, args)!
	h.recheck_room_read(host)!
	return result
}

fn watch_cursor(fields []json2.Any) !int {
	if fields.len != 7 || fields[2].str() != watch_type || fields[3].i64() != 1
		|| fields[4].str() != watch_version {
		return error('Unsupported Vroom binding')
	}
	// Shared validation already established the part and address pairs.
	part := fields[5].as_array()
	target := fields[6].as_array()
	if target.len != 2 || target[0].str() != 'hashish' || target[1] !is map[string]json2.Any
		|| target[1].as_map().len != 0 || part.len != 2 || part[0].i64() != 0
		|| part[1] !is map[string]json2.Any || part[1].as_map().len != 1 {
		return error('Unexpected Vroom binding parameters')
	}
	revision, outside := schema_integer(field(part[1].as_map(), 'since'))
	if outside != 0 || revision < 0 || revision > 2147483647 {
		return error('Invalid Vroom link cursor')
	}
	return int(revision)
}

// True requests a clean release. A state page updates the peer's cursor
// only when acknowledged. Reconnecting from the prior cursor replays it.
fn (mut link RoomLink) accept(frame chord.LinkFrame) !bool {
	f := frame.tuple
	if f.len == 0 || frame.segments.len != 0 { return error('Unexpected Vroom link message') }
	tag := f[0].str()
	same := tag == 'R' && f.len == 2 && f[1].i64() == link.hold
	match contracts.link_command(tag, f.len, link.bound, link.outstanding, same) {
		1 {
			link.cursor = watch_cursor(f)!
			link.hold = f[1].i64()
			link.bound = true
			link.initial = true
			link.next_poll = 0
		}
		2 {
			link.cursor = link.offered
			link.outstanding = false
			link.next_poll = 0
		}
		3 { return true }
		else { return error('Unexpected Vroom link message') }
	}
	return false
}

// A hold has one state member, the most recent page. The first binding is
// a snapshot. Later pages replace the whole member with a Chord root delta.
// Each replacement has its own cursor and no earlier path dictionary.
fn watch_frame(hold i64, initial bool, page json2.Any, compression bool) !chord.LinkFrame {
	replacement := json2.Any([json2.Any('r'), page])
	value := if initial { page } else { json2.Any([replacement]) }
	part := if compression {
		chord.origin_part(value, true)!
	} else {
		json2.Any([json2.Any(0), value])
	}
	member := json2.Any([json2.Any(0), part])
	mut record := [json2.Any(hold)]
	if initial { record << json2.Any([]json2.Any{}) }
	record << json2.Any([member])
	tag := if initial { 'b' } else { 's' }
	return chord.LinkFrame{
		tuple: [json2.Any(tag), json2.Any([json2.Any(record)])]
	}
}

fn (mut link RoomLink) poll(now_ms i64) ![]chord.LinkEffect {
	if !link.bound || link.outstanding || now_ms < link.next_poll { return [] }
	result := link.source.host.call(link.source.root, Operation{
		action:  'vroom.link'
		request: {
			'product': json2.Any(link.source.product)
			'id':      link.room
			'since':   link.cursor
		}
	})!.as_map()
	if str_field(result, 'id') != link.room || str_field(result, 'product') != link.source.product
		|| field(result, 'since').int() != link.cursor || field(result, 'entries') !is []json2.Any {
		return error('Vroom link page mismatch')
	}
	entries := field(result, 'entries').as_array()
	if !link.initial && entries.len == 0 {
		link.next_poll = now_ms + 1000
		return []
	}
	if !contracts.link_page(link.cursor, entries.len, link.initial) {
		return error('Unavailable Vroom link revision')
	}
	through := link.cursor + entries.len
	mut page := result.clone()
	page['revision'] = through
	emitted := link.channel.send(watch_frame(link.hold, link.initial, page, link.compression)!)!
	link.offered = through
	link.outstanding = true
	link.initial = false
	return emitted
}

// stdin carries one base64 frame per line in either mode. Bound the input
// before the decoder sees it. Only tiny control frames are valid here.
struct LinkInput {
mut:
	buffer string
}

fn (mut input LinkInput) next() !([]u8, bool) {
	if !input.buffer.contains('\n') {
		chunk, eof := nativeprocess.link_input()!
		if eof {
			if input.buffer != '' { return error('Unterminated link frame') }
			return []u8{}, true
		}
		input.buffer += chunk
	}
	line := input.buffer.index('\n') or {
		if input.buffer.len > 8193 { return error('Oversized link frame') }
		return []u8{}, false
	}
	raw := input.buffer[..line].trim_string_right('\r')
	input.buffer = input.buffer[line + 1..]
	if raw.len == 0 || raw.len > 8192 { return error('Invalid link frame length') }
	data := base64.decode_strict(raw)!
	if base64.encode(data) != raw { return error('Malformed link input') }
	return data, false
}

fn (mut link RoomLink) dispatch(effects []chord.LinkEffect) !bool {
	mut output := os.stdout()
	for effect in effects {
		match effect.kind {
			.write {
				output.writeln(base64.encode(effect.data))!
				output.flush()
			}
			.message {
				release := link.accept(effect.frame)!
				resumed := link.channel.resume(effect.token, true)!
				if resumed.len != 0 { return error('Unexpected queued message') }
				if release { return true }
			}
			.closed { return error('Vroom link ended') }
			.opened {}
			.fenced { return error('Unexpected Vroom link fence') }
		}
	}
	return false
}

fn serve_room_link(root string, policy string, room string, codec string) ! {
	if !roomfs.valid_room(room) || codec !in ['text', 'binary', 'text+deflate', 'binary+deflate'] {
		return error('Expected a room ID and link codec')
	}
	source := map_source(root, harness_host(policy))!
	clock := time.new_stopwatch()
	mut link := RoomLink{
		source:      source
		room:        room
		compression: codec.ends_with('+deflate')
		channel:     chord.link_channel(chord.LinkChannelOptions{
			codec:       if codec.starts_with('text') {
				chord.LinkCodec.text
			} else {
				chord.LinkCodec.binary
			}
			incarnation: rand.uuid_v7()
			calls:       i64(1)
		}, 0)!
	}
	greeting := link.channel.start()!
	link.dispatch(greeting)!
	mut input := LinkInput{}
	for {
		data, eof := input.next()!
		if eof {
			link.channel.peer_closed()!
			return
		}
		if data.len > 0 {
			events := link.channel.receive(data, clock.elapsed().milliseconds())!
			if link.dispatch(events)! {
				link.channel.close()!
				return
			}
		}
		now := clock.elapsed().milliseconds()
		control := link.channel.tick(now, 0)!
		link.dispatch(control)!
		changes := link.poll(now)!
		link.dispatch(changes)!
	}
}
