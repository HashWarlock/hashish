module testing

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import json2

pub struct ObjectEvent {
pub:
	member int
	at     i64
	value  json2.Any
}

pub struct ObjectUpdates {
pub:
	values  map[int]json2.Any
	failed  []int
	events  []ObjectEvent
	dropped int
}

@[heap]
struct ClientMember {
	start i64
mut:
	waiting bool
	failed  bool
	value   json2.Any = json2.null
	decoder chord.DeltaDecoder
}

@[heap]
struct ClientStream {
mut:
	number  i64
	members map[int]&ClientMember
	events  []ObjectEvent
	dropped int
}

fn (mut stream ClientStream) follow(indices []int) {
	stream.number++
	for idx in stream.members.keys() {
		if idx !in indices { stream.members.delete(idx) }
	}
	for idx in indices {
		if idx !in stream.members {
			stream.members[idx] = &ClientMember{ start: stream.number, waiting: true }
		}
	}
}

fn (mut stream ClientStream) snapshot() !ObjectUpdates {
	mut values := map[int]json2.Any{}
	mut failed := []int{}
	for idx in stream.members.keys().sorted() {
		m := stream.members[idx] or { return error(unavailable) }
		if m.waiting { return error(unavailable) }
		if m.failed {
			failed << idx
		} else {
			values[idx] = model.parse_json(model.encode(m.value))!
		}
	}
	result := ObjectUpdates{values, failed, stream.events.clone(), stream.dropped}
	stream.events.clear()
	stream.dropped = 0
	return result
}

fn (mut stream ClientStream) receive(row []json2.Any) ! {
	mut starts := map[int]i64{}
	if row.len == 5 {
		for item in row[4].as_array() {
			pair := item.as_array()
			if pair[0].i64() > 255 || pair[0].int() in starts || pair[1].i64() == 0 {
				return error(unavailable)
			}
			starts[pair[0].int()] = pair[1].i64()
		}
	}
	mut seen := map[int]bool{}
	for field in 1 .. 3 {
		if field >= row.len { break }
		for item in row[field].as_array() {
			pair := item.as_array()
			if pair[0].i64() > 255 || pair[0].int() in seen { return error(unavailable) }
			idx := pair[0].int()
			seen[idx] = true
			mut m := stream.members[idx] or { continue }
			if !contracts.fixture_stream_take(idx in stream.members, m.waiting, m.start, starts[idx]) {
				continue
			}
			if field == 2 {
				m.failed = true
				m.value = json2.null
				m.decoder = chord.DeltaDecoder{}
			} else {
				ops := site_value(pair[1])!
				if ops !is []json2.Any { return error(unavailable) }
				if m.waiting || m.failed {
					if ops.len == 0 || ops[0] !is []json2.Any || ops[0].as_array().len == 0
						|| ops[0].as_array()[0].str() != 'r' {
						return error(unavailable)
					}
				}
				m.value = m.decoder.apply(m.value, ops)!
				m.failed = false
			}
			m.waiting = false
		}
	}
}

fn (mut s LocalSession) acknowledge(events bool) ! {
	mut frame := [json2.Any('a')]
	if events { frame << json2.Any(1) }
	s.socket.write(site_message(frame)!, .binary_frame)!
}

// The client has a single reader. Pushes can precede any reply. Even
// frames for an already released hold return their connection credit.
fn (mut s LocalSession) pushed(fields []json2.Any) !bool {
	match fields[0].str() {
		'g' { s.streams.delete(fields[1].i64()) }
		's' {
			for part in fields[1].as_array() {
				row := part.as_array()
				mut stream := s.streams[row[0].i64()] or { continue }
				stream.receive(row)!
			}
			s.received++
			s.acknowledge(false)!
		}
		'E' {
			for part in fields[1].as_array() {
				row := part.as_array()
				mut stream := s.streams[row[0].i64()] or { continue }
				if row[1].i64() > 255 { return error(unavailable) }
				if stream.events.len == 256 {
					stream.dropped++
					continue
				}
				stream.events << ObjectEvent{row[1].int(), row[2].i64(), site_value(row[3])!}
			}
			s.acknowledge(true)!
		}
		else { return false }
	}
	return true
}

fn (mut s LocalSession) fence() ! {
	// At most 32 active holds, two state messages in flight. Each
	// additional ping follows the acknowledgements of the previous turn.
	for _ in 0 .. 17 {
		seen := s.received
		pong := s.exchange(site_message([json2.Any('p')])!) or {
			s.finish()
			return error(unavailable)
		}
		if pong.len != 1 || pong[0].str() != 'P' || !s.host.instance.live() {
			s.finish()
			return error(unavailable)
		}
		if s.received - seen < 2 { return }
	}
	return error(unavailable)
}

// Replace the complete followed set. Retained members keep their
// decoder. Removed values disappear before a later frame can use them.
pub fn (object ClientObject) follow(indices []int) ! {
	mut s := object.client.state
	s.gate.lock()
	defer { s.gate.unlock() }
	mut stream := s.streams[object.id] or { return error(unavailable) }
	if s.closed || !s.host.instance.live() || !checked_slots(indices.sorted()) {
		return error(unavailable)
	}
	if stream.members.keys().sorted() == indices.sorted() {
		s.fence()!
	} else {
		data := site_message([json2.Any('F'), json2.Any(object.id),
			json2.Any(indices.map(json2.Any(it))), json2.Any(stream.number + 1)])!
		stream.follow(indices)
		s.socket.write(data, .binary_frame) or {
			s.finish()
			return error(unavailable)
		}
		s.fence()!
	}
	if object.id !in s.streams { return error(unavailable) }
}

// The return contains the current followed members and the events since
// the previous read. Static binding members remain on ClientObject.
pub fn (object ClientObject) updates() !ObjectUpdates {
	mut s := object.client.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.closed || !s.host.instance.live() || object.id !in s.streams { return error(unavailable) }
	s.fence()!
	mut stream := s.streams[object.id] or { return error(unavailable) }
	return stream.snapshot()!
}
