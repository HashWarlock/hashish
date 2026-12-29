module testing

import hashish.internal.contracts
import hashish.internal.model
import json2
import sync

// A fixture emits to every binding that the server granted this source.
// A slow reader cannot stop another connection or hold the emitter in I/O.
pub struct EventSource {
	hub &EventHub = &EventHub{}
}

@[heap]
struct EventHub {
	gate &sync.Mutex = sync.new_mutex()
mut:
	next      i64
	listeners map[i64]EventTarget
	dropped   i64
}

struct EventTarget {
	hold   i64
	member int
	queue  &EventQueue
}

struct EventTicket {
	hub &EventHub
	id  i64
}

@[heap]
struct EventQueue {
	gate &sync.Mutex = sync.new_mutex()
mut:
	waiting []QueuedEvent
	pending int
}

struct Recipient {
	hold   i64
	member int
}

struct QueuedEvent {
	recipients []Recipient
	at         i64
	data       string
}

fn (source EventSource) subscribe(target EventTarget) !EventTicket {
	mut hub := source.hub
	hub.gate.lock()
	defer { hub.gate.unlock() }
	if hub.listeners.len >= 256 { return error(unavailable) }
	hub.next++
	hub.listeners[hub.next] = target
	return EventTicket{hub, hub.next}
}

fn (t EventTicket) dispose() {
	mut hub := t.hub
	hub.gate.lock()
	defer { hub.gate.unlock() }
	hub.listeners.delete(t.id)
}

// A timestamp is supplied by the trusted fixture clock in milliseconds.
// Materialize the value once so subsequent writes cannot change the event.
pub fn (source EventSource) emit(at i64, value json2.Any) ! {
	if at < 0 || at > 9007199254740991 { return error(unavailable) }
	data := model.encode(value)
	if data.len > 16000 { return error(unavailable) }
	model.parse_json(data) or { return error(unavailable) }
	mut hub := source.hub
	hub.gate.lock()
	defer { hub.gate.unlock() }
	// One event message per connection, even when several holds
	// granted this event. Split only to respect the frame byte limit.
	mut queues := []&EventQueue{}
	mut groups := map[int][]Recipient{}
	for _, target in hub.listeners {
		mut i := 0
		for i < queues.len && queues[i] != target.queue { i++ }
		if i == queues.len { queues << target.queue }
		groups[i] << Recipient{target.hold, target.member}
	}
	capacity := 16370 / (data.len + 24)
	for i, recipients in groups {
		mut queue := queues[i]
		queue.gate.lock()
		for j := 0; j < recipients.len; j += capacity {
			if queue.pending + queue.waiting.len >= 32 {
				hub.dropped += recipients.len - j
				break
			}
			end := if j + capacity > recipients.len { recipients.len } else { j + capacity }
			queue.waiting << QueuedEvent{recipients[j..end].clone(), at, data}
		}
		queue.gate.unlock()
	}
}

pub fn (source EventSource) dropped() i64 {
	mut hub := source.hub
	hub.gate.lock()
	defer { hub.gate.unlock() }
	return hub.dropped
}

fn (mut q EventQueue) discard(id i64) {
	q.gate.lock()
	defer { q.gate.unlock() }
	mut kept := []QueuedEvent{}
	for event in q.waiting {
		recipients := event.recipients.filter(it.hold != id)
		if recipients.len > 0 { kept << QueuedEvent{recipients, event.at, event.data} }
	}
	q.waiting = kept
}

fn (mut q EventQueue) take() ([]QueuedEvent, int) {
	q.gate.lock()
	defer { q.gate.unlock() }
	events := q.waiting.clone()
	q.pending += events.len
	q.waiting.clear()
	return events, q.pending - events.len
}

fn (mut q EventQueue) acknowledge(count i64) ! {
	q.gate.lock()
	defer { q.gate.unlock() }
	left := contracts.fixture_stream_ack(true, q.pending, count)
	if left < 0 { return error(unavailable) }
	q.pending = left
}
