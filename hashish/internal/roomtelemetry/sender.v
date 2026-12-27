module roomtelemetry

import hashish.internal.contracts
import hashish.internal.model { field }
import hashish.internal.schema { schema_integer }
import hashish.internal.telemetry
import json2
import sync

@[noinit]
pub struct Sender {
	state &SenderState
}

struct SenderState {
mut:
	gate     &sync.Mutex = sync.new_mutex()
	link     Connection
	recorder &telemetry.IngestRecorder
	queue    &telemetry.IngestSender
	ticket   u64
	sent     int
	written  u64
	dropped  u64
}

pub fn new_sender(b Binding) !Sender {
	if !b.valid() || !b.allowed('send') { return error(unavailable) }
	mut r := telemetry.ingest_recorder(b.capacity)!
	q := r.sender(if b.role == 'worker' {
		telemetry.IngestDestination.worker
	} else {
		telemetry.IngestDestination.page
	})!
	return Sender{&SenderState{
		link:     Connection{ binding: b }
		recorder: r
		queue:    q
	}}
}

pub fn (c Sender) connect() !Greeting {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.queue.stats().stopped || !s.link.binding.allowed('send') { return error(unavailable) }
	return s.link.start()!
}

pub struct Transfer {
pub:
	epoch i64
	kind  string
	data  []u8
}

pub struct Counts {
pub:
	recorder telemetry.IngestRecorderStats
	sender   telemetry.IngestSenderStats
	written  u64
	dropped  u64
	live     bool
}

pub fn (c Sender) stats() Counts {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return Counts{s.recorder.stats(), s.queue.stats(), s.written, s.dropped, s.link.stage == 4}
}

// A producer supplies only reviewed, content-free observations. The page
// boundary accepts spans alone. A worker can also supply aggregate metrics.
pub fn (c Sender) record(batch json2.Any) !int {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	b := s.link.binding
	if s.queue.stats().stopped || !b.allowed('send') { return error(unavailable) }
	b.validate(batch)!
	if b.role == 'worker' { return s.recorder.ingest(batch)! }
	return s.recorder.ingest(json2.Any({
		'spans':   field(batch.as_map(), 'spans')
		'metrics': json2.Any([]json2.Any{})
	}))!
}

pub fn (c Sender) schedule(partial bool) ! {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.link.binding.allowed('send') || !s.queue.send(partial)! { return error(unavailable) }
}

fn (mut s SenderState) settle(ok bool) ! {
	s.queue.settle(s.ticket, ok)!
	s.ticket = 0
	s.sent = 0
}

fn (mut s SenderState) lost() {
	s.link.stage = 0
	if s.ticket != 0 { s.settle(false) or { s.queue.stop() } }
}

pub fn (c Sender) disconnect(epoch i64) {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.link.current(epoch) { s.lost() }
}

// A returned transfer is an effect for this exact connection only. On a
// failed write, disconnect that epoch even when zero bytes were accepted.
pub fn (c Sender) dispatch(now_ms i64) !Transfer {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.queue.stats().stopped { return error(unavailable) }
	allowed := s.link.binding.allowed('send') && s.link.binding.allowed('bind')
	if !allowed { s.lost() }
	action := contracts.ingest_delivery(s.link.stage == 4, allowed, s.queue.stats().waiting > 0, s.ticket != 0)
	next := s.queue.dispatch(now_ms, action == 2)!
	if next.kind != .deliver { return Transfer{ kind: next.kind.str() } }
	s.ticket = next.ticket
	s.sent = span_count(next.batch)
	if !contracts.ingest_request(action == 2, 0, 0, s.link.call, s.link.call) {
		s.lost()
		return error(unavailable)
	}
	data := wire([json2.Any('c'), s.link.call, 0, 0, json2.Any([json2.Any(0), next.batch])]) or {
		s.lost()
		return error(unavailable)
	}
	return Transfer{s.link.epoch, 'deliver', data}
}

pub fn (c Sender) receive(epoch i64, data []u8) ![]u8 {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.link.current(epoch) { return error(unavailable) }
	return s.handle(data) or {
		s.lost()
		return error(unavailable)
	}
}

fn (mut s SenderState) handle(data []u8) ![]u8 {
	if !s.link.binding.allowed('send') { return error(unavailable) }
	f := tuple(data)!
	granted := s.link.binding.allowed('bind')
	if granted && s.link.stage >= 2 && f[0].str() == 'p' { return wire([json2.Any('P')])! }
	match s.link.advance(f, granted)! {
		1 { return wire(s.link.binding.hold())! }
		3 { return wire([json2.Any('a')])! }
		6 {
			if s.ticket == 0 || f[1].i64() != s.link.call { return error(unavailable) }
			if f[0].str() == 'e' {
				s.settle(false)!
			} else {
				row := payload(f[2])!
				telemetry.validate_ingest_receipt(row)!
				n, invalid := schema_integer(field(row.as_map(), 'written'))
				dropped, bad := schema_integer(field(row.as_map(), 'dropped'))
				if invalid != 0 || bad != 0 || !contracts.ingest_ack(s.ticket != 0, s.link.call,
					f[1].i64(), s.sent, n, dropped) {
					return error(unavailable)
				}
				s.settle(true)!
				s.written += u64(n)
				s.dropped += u64(dropped)
			}
			s.link.call++
			return []
		}
		else { return error(unavailable) }
	}
}

// Terminal shutdown. Discard unsent data and fence all copies of the handle.
pub fn (c Sender) close() Transfer {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	bound := s.link.stage == 4
	s.queue.stop()
	s.lost()
	s.recorder.stop(true)
	if bound {
		data := wire([json2.Any('R'), 0]) or { return Transfer{ kind: 'closed' } }
		return Transfer{s.link.epoch, 'release', data}
	}
	return Transfer{ kind: 'closed' }
}
