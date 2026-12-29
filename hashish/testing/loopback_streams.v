module testing

import hashish.internal.chord
import hashish.internal.contracts
import json2
import sync

// Only source callbacks touch the mailbox. Never hold a graph lock over
// encoding or socket I/O. A new subscription always gets a new mailbox.
@[heap]
struct MemberBox {
	gate &sync.Mutex = sync.new_mutex()
mut:
	dirty  bool
	failed bool
	value  json2.Any = json2.null
}

fn (mut box MemberBox) change(kind string, value json2.Any) {
	box.gate.lock()
	defer { box.gate.unlock() }
	box.dirty = true
	box.failed = kind != 'value'
	box.value = value
}

@[heap]
struct MemberWatch {
	observation chord.LiveObservation
	order       chord.RowOrder
	box         &MemberBox
mut:
	fresh  i64
	failed bool
	last   json2.Any = json2.null
}

fn start_member(signal chord.LiveSignal, start i64, order chord.RowOrder) !&MemberWatch {
	mut box := &MemberBox{}
	observation, failed := signal.observe_recovering(fn [mut box] (kind string, value json2.Any) ! {
		box.change(kind, value)
	})!
	return &MemberWatch{ order: order, observation: observation, box: box, fresh: start, failed: failed, last: observation.initial }
}

// Coalesce under pressure, preserving the first set number until the
// first sent value or failure. Recovery always replaces the full root.
fn (mut w MemberWatch) advance() (bool, []json2.Any) {
	mut box := w.box
	box.gate.lock()
	dirty, failed, value := box.dirty, box.failed, box.value
	box.dirty = false
	box.value = json2.null
	box.gate.unlock()
	if !dirty && w.fresh == 0 { return false, []json2.Any{} }
	prior, was_failed := w.last, w.failed
	if dirty {
		w.failed = failed
		w.last = value
	}
	if w.order.key.len > 0 {
		send, ops := w.order.advance_rows(prior, w.last, w.failed, w.fresh > 0, was_failed) or {
			w.failed = true
			w.last = json2.null
			return true, []json2.Any{}
		}
		return send, ops
	}
	if w.failed { return w.fresh > 0 || !was_failed, []json2.Any{} }
	if w.fresh > 0 || was_failed {
		return true, [json2.Any([json2.Any('r'), w.last])]
	}
	ops := chord.difference(prior, w.last)
	return ops.len > 0, ops
}

@[heap]
struct ObjectStream {
mut:
	number  i64
	watches map[int]&MemberWatch
	tickets []EventTicket
}

fn (mut stream ObjectStream) close() {
	for _, w in stream.watches { w.observation.dispose() }
	for ticket in stream.tickets { ticket.dispose() }
	stream.watches.clear()
	stream.tickets.clear()
}

fn initial_follow(fields []json2.Any) bool {
	if fields.len == 7 { return true }
	if fields.len != 13 || fields[12] !is []json2.Any { return false }
	for field in fields[7..12] {
		if field !is json2.Null { return false }
	}
	return true
}

fn (mut stream ObjectStream) replace(obj ObjectBinding, members []json2.Any, number i64, initial bool, authorized bool) ! {
	mut wanted := map[int]bool{}
	for m in members {
		if m.i64() < 0 || m.i64() > 255 { return error(unavailable) }
		wanted[m.int()] = true
	}
	declared := wanted.keys().all(it in obj.followed)
	if !contracts.fixture_follow(authorized, obj.live(),
		declared, members.len, stream.number, number) {
		return error(unavailable)
	}
	for idx in stream.watches.keys() {
		if idx in wanted { continue }
		w := stream.watches[idx] or { return error(unavailable) }
		w.observation.dispose()
		stream.watches.delete(idx)
	}
	for idx in wanted.keys().sorted() {
		if idx in stream.watches { continue }
		source := obj.followed[idx] or { return error(unavailable) }
		order := obj.ordered[idx] or { chord.RowOrder{} }
		first_set := if initial { i64(0) } else { number }
		if gate := obj.observe_gate {
			gate.lock()
			defer { gate.unlock() }
			stream.watches[idx] = start_member(source, first_set, order)!
		} else {
			stream.watches[idx] = start_member(source, first_set, order)!
		}
	}
	stream.number = number
}

fn (mut stream ObjectStream) bind(id i64, obj ObjectBinding, fields []json2.Any, queue &EventQueue, authorized bool) ![]u8 {
	if !checked_slots(obj.followed.keys().sorted()) || !checked_slots(obj.events.keys().sorted()) {
		return error(unavailable)
	}
	for idx in obj.followed.keys() {
		if idx in obj.members { return error(unavailable) }
	}
	if fields.len == 13 {
		set := fields[12].as_array()
		stream.replace(obj, set[0].as_array(), set[1].i64(), true, authorized)!
	}
	for idx, source in obj.events {
		stream.tickets << source.subscribe(EventTarget{id, idx, queue})!
	}
	mut values := obj.members.clone()
	mut failed := []json2.Any{}
	for idx in stream.watches.keys().sorted() {
		w := stream.watches[idx] or { return error(unavailable) }
		if w.failed {
			failed << json2.Any([json2.Any(idx), object_error()])
		} else {
			values[idx] = w.last
		}
	}
	mut members := []json2.Any{}
	for idx in values.keys().sorted() {
		if idx < 0 || idx > 255 { return error(unavailable) }
		members << json2.Any([json2.Any(idx), site_part(values[idx] or { return error(unavailable) })])
	}
	mut row := [json2.Any(id), json2.Any(obj.permissions.map(json2.Any(it))), json2.Any(members)]
	if stream.number > 0 {
		row << json2.Any(failed)
		row << json2.Any(stream.number)
	}
	return site_message([json2.Any('b'), json2.Any([json2.Any(row)])])!
}

fn (stream ObjectStream) state(id i64) ![]u8 {
	mut members := []json2.Any{}
	mut failed := []json2.Any{}
	mut fresh := []json2.Any{}
	for idx in stream.watches.keys().sorted() {
		mut w := stream.watches[idx] or { return error(unavailable) }
		changed, ops := w.advance()
		if !changed { continue }
		if w.failed {
			failed << json2.Any([json2.Any(idx), object_error()])
		} else {
			members << json2.Any([json2.Any(idx), site_part(json2.Any(ops))])
		}
		if w.fresh > 0 {
			fresh << json2.Any([json2.Any(idx), json2.Any(w.fresh)])
			w.fresh = 0
		}
	}
	if members.len == 0 && failed.len == 0 { return []u8{} }
	mut row := [json2.Any(id), json2.Any(members)]
	if failed.len > 0 || fresh.len > 0 { row << json2.Any(failed) }
	if fresh.len > 0 {
		row << json2.Any([]json2.Any{})
		row << json2.Any(fresh)
	}
	return site_message([json2.Any('s'), json2.Any([json2.Any(row)])])!
}
