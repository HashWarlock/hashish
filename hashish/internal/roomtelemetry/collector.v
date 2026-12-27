module roomtelemetry

import hashish.internal.contracts
import hashish.internal.telemetry
import json2
import sync

// Retain the server recorder and the page's minute budget across links.
// The caller keeps one collector per admitted principal and incarnation.
@[noinit]
pub struct Collector {
	state &CollectorState
}

struct CollectorState {
mut:
	gate     &sync.Mutex = sync.new_mutex()
	link     Connection
	recorder &telemetry.IngestRecorder
	budgets  telemetry.IngestPageBudgets
	stopped  bool
}

pub fn new_collector(b Binding) !Collector {
	if !b.valid() || !b.allowed('collect') { return error(unavailable) }
	return Collector{&CollectorState{
		link:     Connection{ binding: b, collector: true }
		recorder: telemetry.ingest_recorder(b.capacity)!
	}}
}

pub fn (c Collector) connect() !Greeting {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.stopped || !s.link.binding.allowed('collect') { return error(unavailable) }
	return s.link.start()!
}

pub fn (c Collector) disconnect(epoch i64) {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.link.current(epoch) { s.link.stage = 0 }
}

pub fn (c Collector) close() {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.stopped = true
	s.link.stage = 0
	s.recorder.stop(true)
}

// The transport supplies trusted time. Invalid traffic retires this link.
// Prior accepted records and page budgets stay with their original owner.
pub fn (c Collector) receive(epoch i64, data []u8, now_ms i64) ![]u8 {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if !s.link.current(epoch) { return error(unavailable) }
	return s.handle(data, now_ms) or {
		s.link.stage = 0
		return error(unavailable)
	}
}

fn (mut s CollectorState) handle(data []u8, now_ms i64) ![]u8 {
	b := s.link.binding
	if now_ms < 0 || now_ms > 9007199254740991 || !b.allowed('collect') {
		return error(unavailable)
	}
	f := tuple(data)!
	granted := s.link.binding.allowed('bind')
	if granted && s.link.stage >= 2 && f[0].str() == 'p' { return wire([json2.Any('P')])! }
	if s.link.stage in [3, 4] && f[0].str() == 'R' && f[1].i64() == 0 {
		s.link.stage = 0
		return []
	}
	match s.link.advance(f, granted)! {
		1, 4 { return [] }
		2 { return wire(b.bound())! }
		5 {
			if !contracts.ingest_request(s.link.stage == 4, f[3].i64(), f[2].i64(),
				s.link.call, f[1].i64()) {
				return error(unavailable)
			}
			batch := payload(f[4])!
			b.validate(batch)!
			if !b.allowed('collect') || !b.allowed('bind') { return error(unavailable) }
			receipt := if b.role == 'worker' {
				s.recorder.ingest_worker(b.worker_host, batch)!
			} else {
				s.recorder.ingest_page(mut s.budgets, now_ms, b.incarnation, true,
					{
						'chord.principal': json2.Any(b.principal)
					}, batch)!
			}
			s.link.call++
			value := {
				'written': json2.Any(receipt.written)
				'dropped': receipt.dropped
			}
			return wire([json2.Any('r'), f[1], json2.Any([json2.Any(0), json2.Any(value)])])!
		}
		else { return error(unavailable) }
	}
}

// Drain only the owner's records. Reading a full interval never consumes
// live metrics from the current interval. Collection itself is untraced.
pub fn (c Collector) take(now_ms i64, partial bool) !json2.Any {
	mut s := c.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.stopped || now_ms < 0 || now_ms > 9007199254740991 || !s.link.binding.allowed('read') {
		return error(unavailable)
	}
	batch := s.recorder.take(now_ms, partial)!
	s.recorder.release()
	return batch
}
