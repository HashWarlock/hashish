module testing

import hashish.internal.chord
import hashish.internal.contracts
import json2
import sync

// Registration and authorization belong only to trusted fixture code.
// Admission gets the authenticated actor, never a claimed wire principal.
pub struct TestObject {
pub:
	name string
	version int
	fingerprint string
	admit fn (Actor,json2.Any) !ObjectBinding @[required]
}

pub struct ObjectBinding {
	// Refresh host-owned sources once per collection, separately from
	// the admission checks that can run several times for one push.
	refresh ?fn () !
	// Serializes the snapshot with writes in a built-in fixture.
	observe_gate ?&sync.Mutex
	// Only trusted fixtures can select a merge strategy. Each ordered
	// signal publishes validated, sorted rows with unique keys.
	ordered map[int]chord.RowOrder
pub:
	permissions []int
	members map[int]json2.Any
	followed map[int]chord.LiveSignal
	events map[int]EventSource
	methods []int
	payloads map[int]PayloadMethod
	live fn () bool @[required]
	invoke fn (int,json2.Any) !json2.Any @[required]
	close Cleanup @[required]
}

fn test_objects(inputs []TestObject) ![]TestObject {
	if inputs.len > 64 { return error(unavailable) }
	mut names := map[string]bool{}
	for o in inputs {
		key := o.name + '/' + o.version.str()
		if !label(o.name) || o.version < 1 || o.fingerprint.len != 16 ||
			!o.fingerprint.bytes().all(it.is_digit() || it in 97 .. 103) || key in names {
			return error(unavailable)
		}
		names[key] = true
	}
	return inputs.clone()
}

// One session per socket, mutated only on the owning listener thread.
struct ObjectSession {
	site Loopback
	req Probe
mut:
	last i64 = 1
	handles map[i64]ObjectBinding
	streams map[i64]&ObjectStream
	events &EventQueue = &EventQueue{}
	pending int
	gone []i64
	fence bool
	frames int
	reply_for i64
}

fn (o ObjectSession) active() bool {
	return o.site.host.authenticate(o.req.bearer) != none && o.site.accepts(o.req.host)
		&& o.site.host.instance.tree.intact()
}

fn (mut o ObjectSession) release(id i64) {
	obj := o.handles[id] or { return }
	o.handles.delete(id)
	if mut stream := o.streams[id] {
		stream.close()
		o.streams.delete(id)
		o.events.discard(id)
	}
	obj.close() or {
		mut host := o.site.host.instance
		host.gate.lock()
		host.hold_failed = true
		host.gate.unlock()
	}
}

fn (mut o ObjectSession) dispose() {
	for id in o.handles.keys() { o.release(id) }
}

fn object_error() json2.Any {
	return {'kind':json2.Any('plugin'),'code':'unavailable','message':unavailable}
}

fn checked_slots(indexes []int) bool {
	if indexes.len > 256 { return false }
	mut previous := -1
	for i in indexes {
		if i <= previous || i > 255 { return false }
		previous = i
	}
	return true
}

fn (mut o ObjectSession) acquire(id i64, fields []json2.Any, session string) ![]u8 {
	actor := o.site.host.authenticate(o.req.bearer) or { return error(unavailable) }
	objects := if session == '' { o.site.options.objects } else {
		o.site.sessions[session] or { return error(unavailable) }
	}
	for obj in objects {
		if obj.name != fields[2].str() || obj.version != fields[3].i64()
			|| obj.fingerprint != fields[4].str() { continue }
		bound := obj.admit(actor,site_value(fields[5])!)!
		mut acquired := false
		defer {
			if !acquired {
				o.handles[id] = bound
				o.release(id)
			}
		}
		if !checked_slots(bound.permissions) || !checked_slots(bound.methods)
			|| bound.members.len > 256 || !valid_payloads(bound) || !bound.live() { return error(unavailable) }
		mut stream := &ObjectStream{}
		o.streams[id] = stream
		wire := stream.bind(id,bound,fields,o.events,o.active())!
		if !o.active() || !bound.live() { return error(unavailable) }
		o.handles[id] = ObjectBinding{...bound,methods:bound.methods.clone(),payloads:bound.payloads.clone(),members:map[int]json2.Any{},
			followed:bound.followed.clone(),events:bound.events.clone(),ordered:bound.ordered.clone()}
		o.pending++
		if session != '' { o.reply_for = id }
		acquired = true
		return wire
	}
	return error(unavailable)
}

fn (mut o ObjectSession) call(frame chord.LinkFrame, expected int) ![]u8 {
	fields := frame.tuple
	if fields.len !in [5,6] || fields[1].i64() != expected || expected !in 1 .. 257 {
		return error(unavailable)
	}
	id,method := fields[2].i64(),fields[3].i64()
	failure := site_message([json2.Any('e'),fields[1],object_error()])!
	obj := o.handles[id] or { return failure }
	allowed := contracts.fixture_held_call(o.active(),id in o.handles,obj.live(),
		int(method) in obj.methods,fields[1].i64(),expected,method)
	mut ok := allowed
	mut answer := []u8{}
	if allowed {
		answer = obj.execute(frame, int(method), o.site.options.large_segments) or {
			ok = false
			[]u8{}
		}
	}
	state := contracts.fixture_held_result(allowed,o.active(),obj.live(),ok)
	if state == 0 {
		o.release(id)
		o.gone << id
	}
	if state != 2 { return failure }
	o.reply_for = id
	return answer
}

fn (mut o ObjectSession) receive(expected int, raw []u8) !([]u8,bool) {
	o.frames++
	if o.frames > 1025 { return error(unavailable) }
	o.reply_for = 0
	if expected == 0 {
		if raw.len > 16384 { return error(unavailable) }
		return o.site.answer(o.req,expected,raw)!,true
	}
	frame := site_frame(raw, o.site.options.large_segments)!
	fields := frame.tuple
	tag := fields[0].str()
	if tag == 'c' && fields[2].i64() == 1 { return o.site.answer(o.req,expected,raw)!,true }
	instance := o.site.host.instance
	instance.enter()!
	defer { instance.work.done() }
	if !o.active() { return error(unavailable) }
	match tag {
		'H' {
			address := fields[6].as_array()
			session := hold_target(address)!
			id := fields[1].i64()
			if !contracts.fixture_bind(o.active(),session == '' || session_name(session),initial_follow(fields),id,o.last,o.handles.len) {
				return error(unavailable)
			}
			o.last = id
			result := o.acquire(id,fields,session) or {
				if session != '' || err.msg() == 'forbidden' {
					code := if err.msg() == 'worker_refused' { 'worker_refused' } else { 'forbidden' }
					failure := json2.Any({'kind':json2.Any('plugin'),'code':code,'message':unavailable})
					return site_message([json2.Any('f'),fields[1],json2.Any('d'),failure])!,false
				}
				return site_message([json2.Any('f'),fields[1],json2.Any('d'),object_error()])!,false
			}
			return result,false
		}
		'c' { return o.call(frame,expected)!,true }
		'R' {
			id := fields[1].i64()
			if id < 2 || id > o.last { return error(unavailable) }
			o.release(id)
			return []u8{},false
		}
		'F' {
			id := fields[1].i64()
			stream_obj := o.handles[id] or { return []u8{},false }
			mut stream := o.streams[id] or { return error(unavailable) }
			if stream_obj.live() {
				stream.replace(stream_obj,fields[2].as_array(),fields[3].i64(),false,o.active())!
			}
			return []u8{},false
		}
		'a' {
			if fields.len == 2 {
				o.events.acknowledge(fields[1].i64())!
			} else {
				left := contracts.fixture_stream_ack(false,o.pending,1)
				if left < 0 { return error(unavailable) }
				o.pending = left
			}
			return []u8{},false
		}
		'p' {
			o.fence = true
			return site_message([json2.Any('P')])!,false
		}
		else { return error(unavailable) }
	}
}
