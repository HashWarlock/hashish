module engine

// A portfolio route is a dedicated pair of protocol 5 links. No child
// chooses an origin, actor, root, policy, launcher argument or tool name.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { field, str_field }
import hashish.internal.nativeprocess
import hashish.internal.roomfs
import hashish.internal.schema { schema_integer }
import hashish.internal.telemetry
import json2
import rand

const remote_denied = 'Vroom link unavailable'

struct RemoteAddress {
	product string
	room    string
	since   int
}

fn remote_address(frame chord.LinkFrame) !RemoteAddress {
	f := frame.tuple
	if f.len != 7 || f[0].str() != 'H' || f[1].i64() != 1 || f[3].i64() != 2
		|| frame.segments.len != 0 { return error(remote_denied) }
	target := f[6].as_array()
	if target.len != 2 || target[0].str() != 'hashish' || target[1] !is map[string]json2.Any {
		return error(remote_denied)
	}
	params := target[1].as_map()
	product := str_field(params, 'product')
	room := str_field(params, 'room')
	if params.len != 2 || product == '' || !roomfs.valid_room(room) { return error(remote_denied) }
	// Remove the address at the relay. The upstream pipe already belongs
	// to the chosen product and room and accepts no routing parameters.
	mut local := f.clone()
	local[6] = json2.Any([json2.Any('hashish'), json2.Any(map[string]json2.Any{})])
	return RemoteAddress{product, room, watch_cursor(local)!}
}

fn remote_hold(since int) chord.LinkFrame {
	mut fields := follow_hold(since).tuple.clone()
	fields[3] = 2
	fields[4] = watch_revision_version
	return chord.LinkFrame{tuple: fields}
}

struct RemoteLink {
	source MapSource
	room   string
	origin string
	key    string
mut:
	down      chord.LinkChannel
	up        chord.LinkChannel
	child     ?&nativeprocess.LinkProcess
	lines     FollowLines
	calls     chord.CallWindow
	last_call i64 = -1
	on_pipe   map[i64]telemetry.Span
	cursor    int
	offered   int
	waiting   bool
	bound     bool
	closed    bool
	turn      int
	renewed   i64
}

fn (mut r RemoteLink) close() {
	r.closed = true
	r.calls = chord.CallWindow{}
	for _, pending in r.on_pipe { pending.finish('failure') or {} }
	r.on_pipe.clear()
	r.lines = FollowLines{}
	if mut child := r.child {
		child.close()
		r.child = none
	}
	r.up.close() or {}
	r.down.close() or {}
}

// The pipe hard limit is 381 bytes before base64. Never forward the
// original browser payload. Rebuild only the approved method and controls.
fn (mut r RemoteLink) forward(effects []chord.LinkEffect) ! {
	mut worker := r.child or { return error(remote_denied) }
	for effect in effects {
		if effect.kind != .write || !worker.send(effect.data) { return error(remote_denied) }
	}
}

fn (mut r RemoteLink) send(frame chord.LinkFrame) ! {
	writes := r.up.send(frame)!
	r.forward(writes)!
}

fn (mut r RemoteLink) start_calls(batch []chord.RemoteCall) ! {
	for item in batch {
		// Aborting a synchronous call frees a logical slot immediately,
		// but the pipe can still contain its result. Bound that debt too.
		if r.on_pipe.len >= 8 { return error(remote_denied) }
		// Only an admitted, argument-free browser call can reach this pipe.
		// Mint the carrier here using the product process's own hello.
		trace := revision_trace(r.up.status().peer, item.id)!
		r.on_pipe[item.id] = r.source.revision_span(trace, false)!
		r.send(chord.LinkFrame{tuple: [json2.Any('c'), item.id, item.hold, 0,
			json2.Any(json2.null), json2.Any(json2.null), telemetry.root_carrier(trace)]})!
	}
}

fn (mut r RemoteLink) launch(now i64) ! {
	r.up = chord.link_channel(chord.LinkChannelOptions{
		incarnation: rand.uuid_v4()
		calls: i64(1)
	}, now)!
	r.child = nativeprocess.launch_map_link(r.room, r.source.root, r.source.host.path,
		supervisor_env(r.source, r.room))!
	writes := r.up.start()!
	r.forward(writes)!
}

// Called only after LinkChannel has validated the schema. Cancel a waiter
// locally. An in-flight abort goes upstream before the next call can start.
fn (mut r RemoteLink) command(frame chord.LinkFrame) ! {
	t := frame.tuple
	match t[0].str() {
		'a', 'R' {
			same := t.len == 2 && t[1].i64() == 1
			action, next := contracts.link_command(t[0].str(), t.len, true, r.waiting,
				same, r.cursor, r.offered)
			if action == 3 {
				r.closed = true
				return
			}
			if action != 2 { return error(remote_denied) }
			r.cursor = next
			r.waiting = false
			r.send(chord.LinkFrame{tuple: [json2.Any('a')]})!
		}
		'c' {
			id := t[1].i64()
			if !contracts.remote_method(r.bound, t.len, t[2].i64(), t[3].i64(), r.last_call,
				id, r.calls.count()) { return error(remote_denied) }
			r.last_call = id
			batch := r.calls.submit(chord.RemoteCall{id: id, hold: 1})!
			r.start_calls(batch)!
		}
		'x' {
			id := t[1].i64()
			if r.calls.remove(id) || !r.calls.running(id) { return }
			r.send(chord.LinkFrame{tuple: [json2.Any('x'), id]})!
			batch := r.calls.freed(id)!
			r.start_calls(batch)!
		}
		else { return error(remote_denied) }
	}
}

// Results from an aborted call can be in the pipe. Never forward them or
// free another slot. Rebuild a scalar reply rather than copying its payload.
fn (mut r RemoteLink) reply(t []json2.Any) ![]chord.LinkEffect {
	if t.len != 3 { return error(remote_denied) }
	id := t[1].i64()
	part := t[2].as_array()
	number, invalid := schema_integer(part[1])
	if part[0].i64() != 0 || invalid != 0 { return error(remote_denied) }
	action := contracts.remote_reply(id in r.on_pipe, r.calls.running(id), number, r.offered)
	if action == 0 { return error(remote_denied) }
	span := r.on_pipe[id] or { return error(remote_denied) }
	r.on_pipe.delete(id)
	// A valid late response still completed in the worker. The aborted
	// request cannot release another credit or expose this result.
	span.finish('success')!
	if action == 1 { return [] }
	writes := r.down.send(chord.LinkFrame{
		tuple: [json2.Any('r'), id, json2.Any([json2.Any(0), number])]
	})!
	batch := r.calls.freed(id)!
	r.start_calls(batch)!
	return writes
}

fn (mut r RemoteLink) page(frame chord.LinkFrame) ![]chord.LinkEffect {
	if r.waiting { return error(remote_denied) }
	page := follow_page(frame, !r.bound)!
	through := watch_page_end(r.room, r.source.product, r.cursor, !r.bound, page)!
	advertised, outside := schema_integer(field(page, 'revision'))
	if outside != 0 || contracts.follow_offer(r.cursor, through, advertised, !r.bound, false) != 1 {
		return error(remote_denied)
	}
	r.offered = through
	r.waiting = true
	r.bound = true
	return r.down.send(frame)!
}

// Both sides own their own heartbeat. No child control ever passes through
// as a parent notification. A failed turn discards all output from the turn.
fn collect_writes(effects []chord.LinkEffect, mut output []json2.Any) ! {
	for effect in effects {
		if effect.kind != .write || output.len >= 32 { return error(remote_denied) }
		output << json2.Any(chord.decode_text(effect.data)!.tuple)
	}
}

fn (mut r RemoteLink) upstream(effects []chord.LinkEffect, mut output []json2.Any) ! {
	for event in effects {
		match event.kind {
			.opened {
				limit := r.up.status().peer_calls or { return error(remote_denied) }
				if limit != 1 { return error(remote_denied) }
				r.calls.opened(limit)!
				r.send(remote_hold(r.cursor))!
			}
			.write { r.forward([event])! }
			.message {
				writes := if event.frame.tuple[0].str() == 'r' {
					r.reply(event.frame.tuple)!
				} else {
					r.page(event.frame)!
				}
				collect_writes(writes, mut output)!
				if r.up.resume(event.token, true)!.len != 0 { return error(remote_denied) }
			}
			else { return error(remote_denied) }
		}
	}
}

fn (mut r RemoteLink) drain(now i64, mut output []json2.Any) ! {
	mut child := r.child or { return error(remote_denied) }
	// Bound each HTTP turn to 512 KiB of new pipe input. A partial frame
	// stays with this exact link and cannot survive release or revocation.
	for _ in 0 .. 128 {
		alive, data, diagnostics, _ := child.poll()!
		if !alive || diagnostics != 0 { return error(remote_denied) }
		if data == '' { break }
		for frame in r.lines.receive(data)! {
			batch := r.up.receive(frame, now)!
			r.upstream(batch, mut output)!
		}
	}
	control := r.up.tick(now, 0)!
	r.upstream(control, mut output)!
}

fn (mut r RemoteLink) exchange(frames []chord.LinkFrame, now i64) ![]json2.Any {
	mut output := []json2.Any{}
	first := r.turn == 0
	if first {
		r.down = chord.link_channel(chord.LinkChannelOptions{
			incarnation: rand.uuid_v4()
			calls: i64(8)
		}, now)!
		collect_writes(r.down.start()!, mut output)!
	}
	for i, frame in frames {
		if r.closed { return error(remote_denied) }
		for event in r.down.receive(chord.encode_text(frame)!, now)! {
			match event.kind {
				.opened {
					if !first || i != 0 { return error(remote_denied) }
				}
				.write { collect_writes([event], mut output)! }
				.message {
					if first {
						if i != 1 { return error(remote_denied) }
						// The owner already validated and admitted this exact hold.
						r.launch(now)!
					} else {
						r.command(event.frame)!
					}
					if r.down.resume(event.token, true)!.len != 0 { return error(remote_denied) }
				}
				else { return error(remote_denied) }
			}
		}
	}
	if r.closed { return [] }
	collect_writes(r.down.tick(now, 0)!, mut output)!
	r.drain(now, mut output)!
	return output
}
