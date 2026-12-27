module engine

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_uuid }
import hashish.internal.roomfs
import hashish.internal.schema { schema_integer }
import hashish.internal.telemetry
import json2
import os
import rand
import time

// One read-only binding per local process. This is a Hashish contract on
// Chord's wire. Its version marker is independent of the session identity.
const watch_type = 'hashish.vroom.watch'
const watch_version = '8bb526bc07a20964'
// Version 2 adds one argument-free revision() method to the watch.
const watch_revision_version = '1f2270ae50d2c9df'

struct RoomLink {
	source      MapSource
	room        string
	compression bool
	trace_scope string
mut:
	channel     chord.LinkChannel
	hold        i64
	bound       bool
	initial     bool
	outstanding bool
	cursor      int
	offered     int
	next_poll   i64
	revisions   bool
	last_call   i64 = -1
}

// The request is always constructed by the launcher. The peer can select
// a cursor but cannot name a second product, room, actor, method or tool.
fn (h Harness) link_read(host Host, access UserAccess, request map[string]json2.Any) !json2.Any {
	if h.broker.product_id != str_field(request, 'product') || host.user == '' {
		return error('Vroom link product changed')
	}
	skills := h.map_skills(host.actor, access.workflow_only)
	name := skills['vroom.read'] or { return error('Vroom link access denied') }
	if 'since' !in request {
		summary := h.invoke(host, name, {'id': field(request, 'id')})!.as_map()
		h.recheck_room_read(host)!
		if str_field(summary, 'id') != str_field(request, 'id') { return error('Invalid room') }
		return field(summary, 'revision')
	}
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
	if fields.len != 7 || fields[2].str() != watch_type
		|| !((fields[3].i64() == 1 && fields[4].str() == watch_version)
		|| (fields[3].i64() == 2 && fields[4].str() == watch_revision_version)) {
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
	action, acknowledged := contracts.link_command(tag, f.len, link.bound, link.outstanding, same,
		link.cursor, link.offered)
	match action {
		1 {
			link.cursor = watch_cursor(f)!
			link.hold = f[1].i64()
			link.revisions = f[3].i64() == 2
			link.bound = true
			link.initial = true
			link.next_poll = 0
		}
		2 {
			link.cursor = acknowledged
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

// Check the exact revisions supplied by the reader before encoding bytes.
// Never infer continuity from the page length alone.
fn (link &RoomLink) page_end(result map[string]json2.Any) !int {
	return watch_page_end(link.room, link.source.product, link.cursor, link.initial, result)!
}

fn watch_page_end(room string, product string, cursor int, initial bool, result map[string]json2.Any) !int {
	since, invalid := schema_integer(field(result, 'since'))
	if invalid != 0 || str_field(result, 'id') != room
		|| str_field(result, 'product') != product || field(result, 'entries') !is []json2.Any {
		return error('Vroom link page mismatch')
	}
	entries := field(result, 'entries').as_array()
	through := contracts.link_page(cursor, since, entries.len, initial)
	if through < 0 { return error('Unavailable Vroom link revision') }
	for i, entry in entries {
		if entry !is map[string]json2.Any { return error('Invalid Vroom entry') }
		revision, outside := schema_integer(field(entry.as_map(), 'revision'))
		if outside != 0 || !contracts.link_revision(cursor, i, revision) {
			return error('Noncontiguous Vroom link page')
		}
	}
	return through
}

fn (mut link RoomLink) poll(now_ms i64) ![]chord.LinkEffect {
	next := contracts.link_poll(link.bound, link.outstanding, now_ms, link.next_poll)
	if next == 0 { return [] }
	if next < 0 { return error('Invalid Vroom link poll clock') }
	result := link.source.host.call(link.source.root, Operation{
		action:  'vroom.link'
		request: {
			'product': json2.Any(link.source.product)
			'id':      link.room
			'since':   link.cursor
		}
	})!.as_map()
	through := link.page_end(result)!
	if through == 0 {
		link.next_poll = next
		return []
	}
	mut page := result.clone()
	page['revision'] = through
	emitted := link.channel.send(watch_frame(link.hold, link.initial, page, link.compression)!)!
	link.offered = through
	link.outstanding = true
	link.initial = false
	return emitted
}

fn (mut link RoomLink) dispatch(mut wire chord.ByteLink, inbox &RoomInbox, effects []chord.LinkEffect) !bool {
	for effect in effects {
		match effect.kind {
			.write {
				wire.send(effect.data)
				if inbox.ended || inbox.rejected { return error('Vroom output failed') }
			}
			.message {
				if link.revisions && effect.frame.tuple[0].str() in ['c', 'x'] {
					// The provider executes synchronously. By the time an abort
					// arrives, the reply is on the pipe. The relay discards it.
					if effect.frame.tuple[0].str() == 'c' {
						reply := link.revision_call(effect.frame)!
						for write in link.channel.send(reply)! {
							if write.kind != .write { return error('Vroom call failed') }
							wire.send(write.data)
							if inbox.ended || inbox.rejected { return error('Vroom output failed') }
						}
					}
					if link.channel.resume(effect.token, true)!.len != 0 { return error('Queued Vroom call') }
					continue
				}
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

// A port may already have buffered messages when the owner registers its
// listener. Never process a nested send or read product data in a callback.
struct RoomInbox {
mut:
	messages [][]u8
	rejected bool
	ended    bool
}

fn (mut inbox RoomInbox) accept(data []u8) {
	if inbox.ended || inbox.rejected { return }
	if data.len == 0 || data.len > 6144 || inbox.messages.len >= 32 {
		inbox.rejected = true
		inbox.messages = [][]u8{}
		return
	}
	inbox.messages << data[..data.len].clone()
}

// The owner controls when one turn ends. The peer only supplies frames.
// The launcher sets the identity and room before the first byte is sent.
fn (mut link RoomLink) run(mut wire chord.ByteLink, advance fn () !) ! {
	clock := time.new_stopwatch()
	mut inbox := &RoomInbox{}
	defer { wire.close() }
	wire.on_close(fn [mut inbox] () { inbox.ended = true })
	wire.on_message(fn [mut inbox] (data []u8) { inbox.accept(data) })
	if inbox.ended || inbox.rejected { return error('Vroom link unavailable') }
	greeting := link.channel.start()!
	link.dispatch(mut wire, inbox, greeting)!
	for {
		if !inbox.rejected && !inbox.ended && inbox.messages.len == 0 { advance()! }
		if inbox.rejected { return error('Unexpected Vroom link backlog') }
		if inbox.ended {
			link.channel.peer_closed()!
			return
		}
		if inbox.messages.len > 0 {
			data := inbox.messages.pop_left()
			events := link.channel.receive(data, clock.elapsed().milliseconds())!
			if link.dispatch(mut wire, inbox, events)! {
				link.channel.close()!
				return
			}
		}
		now := clock.elapsed().milliseconds()
		control := link.channel.tick(now, 0)!
		link.dispatch(mut wire, inbox, control)!
		changes := link.poll(now)!
		link.dispatch(mut wire, inbox, changes)!
	}
}

fn serve_room_link(root string, policy string, room string, codec string) ! {
	if !roomfs.valid_room(room) || codec !in ['text', 'binary', 'text+deflate', 'binary+deflate'] {
		return error('Expected a room ID and link codec')
	}
	source := map_source(root, harness_host(policy))!
	serve_source_link(source, room, codec)!
}

fn serve_source_link(source MapSource, room string, codec string) ! {
	binding := os.getenv('HASHISH_ROOM_BINDING')
	if binding != '' && binding != supervisor_binding(source, room) {
		return error('Vroom link identity changed')
	}
	incarnation := rand.uuid_v7()
	mut link := RoomLink{
		trace_scope: if binding != '' { incarnation } else { '' }
		source:      source
		room:        room
		compression: codec.ends_with('+deflate')
		channel:     chord.link_channel(chord.LinkChannelOptions{
			codec:       if codec.starts_with('text') {
				chord.LinkCodec.text
			} else {
				chord.LinkCodec.binary
			}
			incarnation: incarnation
			calls:       i64(1)
		}, 0)!
	}
	mut pipe := &RoomPipe{}
	mut wire := chord.ipc_link(mut pipe)
	link.run(mut wire, fn [mut pipe] () ! { pipe.advance()! })!
}

fn revision_trace(scope string, id i64) !string {
	if !valid_uuid(scope) || id < 0 || id > 9007199254740991 {
		return error('Invalid Vroom trace')
	}
	return 'watch:' + scope + ':' + id.str()
}

// The relay alone may supply a parent. A carrier never confers authority.
// Reconstruct its exact value from this pipe and call before recording it.
fn revision_parent(scope string, f []json2.Any) !string {
	mut expected := ''
	mut exact := false
	empty := f.len == 7 && f[4] is json2.Null && f[5] is json2.Null
	if empty && scope != '' && f[6] is map[string]json2.Any && f[6].as_map().len == 2 {
		expected = revision_trace(scope, f[1].i64())!
		exact = telemetry.ingest_extract(f[6]).inject() == telemetry.root_carrier(expected)
	}
	if !contracts.revision_envelope(f.len, scope != '', empty, exact) {
		return error('Invalid Vroom trace')
	}
	return expected
}

fn (source MapSource) revision_span(trace string, method bool) !telemetry.Span {
	run := telemetry.RunTrace{source.root, trace, source.host.user}
	if method {
		return run.start(source.host.actor, 'chord.method', 'method:' + trace.all_after(':'))!
	}
	return run.start(source.host.actor, 'chord.call', trace)!
}

// Deliver a fresh head without advancing the separately acknowledged page.
// Reading it is a real, brokered operation in the product process.
fn (mut link RoomLink) revision_call(frame chord.LinkFrame) !chord.LinkFrame {
	f := frame.tuple
	parent := revision_parent(link.trace_scope, f)!
	if f[0].str() != 'c' || frame.segments.len != 0 || link.hold != 1
		|| !contracts.remote_method(link.bound && !link.initial && link.revisions, 4,
			f[2].i64(), f[3].i64(), link.last_call, f[1].i64(), 0) {
		return error('Invalid Vroom call')
	}
	link.last_call = f[1].i64()
	if parent == '' { return link.read_revision(f[1])! }
	span := link.source.revision_span(parent, true)!
	reply := link.read_revision(f[1]) or {
		span.finish('failure')!
		return err
	}
	span.finish('success')!
	return reply
}

fn (link &RoomLink) read_revision(call json2.Any) !chord.LinkFrame {
	head := link.source.host.call(link.source.root, Operation{
		action: 'vroom.link'
		request: {'product': json2.Any(link.source.product), 'id': link.room}
	})!
	number, invalid := schema_integer(head)
	if invalid != 0 || number < link.offered || number < 1 || number > max_int {
		return error('Invalid Vroom revision')
	}
	return chord.LinkFrame{
		tuple: [json2.Any('r'), call, json2.Any([json2.Any(0), head])]
	}
}
