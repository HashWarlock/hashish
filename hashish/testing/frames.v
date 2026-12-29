module testing

import encoding.utf8
import hashish.internal.contracts
import sync

// A bounded observation of a synthetic Chord message. This is a test
// counter, never a decoder for accepting traffic from an untrusted peer.
pub struct SentFrame {
pub:
	kind     string = 'other'
	id       i64
	contract string
	params   string
}

struct FrameCursor {
	data []u8
mut:
	at int = 1
}

fn (mut r FrameCursor) number() ?i64 {
	mut n := i64(0)
	for i in 0 .. 8 {
		if r.at >= r.data.len { return none }
		b := r.data[r.at]
		r.at++
		if i == 7 && b > 15 { return none }
		n |= i64(b & 127) << (i * 7)
		if b < 128 { return n }
	}
	return none
}

fn (mut r FrameCursor) read(size i64) ?[]u8 {
	if !contracts.link_segment(r.at, r.data.len, size) { return none }
	offset := r.at
	r.at += int(size)
	return r.data[offset..r.at]
}

fn (mut r FrameCursor) hold(id i64) ?SentFrame {
	length := r.number()?
	name := r.read(length)?.bytestr()
	r.number()? // Version
	r.read(8)? // Opaque fingerprint
	prefix := r.number()?
	if prefix & 1 != 0 { return none }
	params := r.read(prefix / 2)?.bytestr()
	if !utf8.validate_str(name) || !utf8.validate_str(params) { return none }
	return SentFrame{'hold', id, name, params}
}

// As in Pi's page observer, read the low five kind bits and the first
// unsigned field. Do not expand deflated params or expose binary segments.
pub fn frame_of(data []u8) SentFrame {
	if data.len < 2 || data.len > 4194304 { return SentFrame{} }
	mut r := FrameCursor{ data: data }
	kind := int(data[0] & 31)
	id := r.number() or { return SentFrame{} }
	// A traced or wrapped hold has another header before the name. The
	// page-only projection must never report a trace as a contract.
	valid := kind != 1 || data[0] & 0xc0 == 0
	hold := if valid && kind == 1 { r.hold(id) or { SentFrame{} } } else { SentFrame{} }
	match contracts.frame_observation(kind, valid, hold.kind == 'hold') {
		1 { return hold }
		2 { return SentFrame{ kind: 'release', id: id } }
		3 { return SentFrame{ kind: 'call', id: id } }
		19 { return SentFrame{ kind: 'follow', id: id } }
		else { return SentFrame{} }
	}
}

struct HeldFrame {
	data     []u8
	observed SentFrame
}

@[heap]
struct FrameState {
	forward fn ([]u8) ! @[required]
mut:
	gate  &sync.Mutex = sync.new_mutex()
	armed bool
	text  string
	busy  bool
	bytes int
	queue []HeldFrame
	sent  []SentFrame
}

// A per-link outbound recorder for compiled test fixtures. The caller
// retains the underlying transport and controls its receive and close.
pub struct RecordedLink {
	state &FrameState @[required]
}

pub fn recorded_link(forward fn ([]u8) !) RecordedLink {
	return RecordedLink{ state: &FrameState{ forward: forward } }
}

const frame_busy = 'Vroom test link busy or at capacity'
const frame_refused = 'Vroom test link refused a message'

pub fn (l RecordedLink) gate(text string) ! {
	mut s := l.state
	s.gate.lock()
	defer { s.gate.unlock() }
	if s.busy || text.len > 4096 || !utf8.validate_str(text) { return error(frame_busy) }
	s.text = text.clone()
	s.armed = true
}

pub fn (l RecordedLink) sent() []SentFrame {
	mut s := l.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.sent.clone()
}

pub fn (l RecordedLink) holds() []SentFrame {
	return l.sent().filter(it.kind == 'hold')
}

pub fn (l RecordedLink) held() []SentFrame {
	mut s := l.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.queue.map(it.observed)
}

pub fn (l RecordedLink) gated() bool {
	mut s := l.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.queue.len != 0
}

pub fn (l RecordedLink) send(data []u8) ! {
	mut s := l.state
	s.gate.lock()
	room := contracts.channel_room(s.sent.len + s.queue.len, s.bytes, data.len, 4096, 8388608)
	hit := room && s.armed && (s.text == '' || data.bytestr().contains(s.text))
	action := contracts.frame_submit(!s.busy, room, s.queue.len, s.armed, hit)
	if action == 0 {
		s.gate.unlock()
		return error(frame_busy)
	}
	item := frame_of(data)
	if action == 2 {
		s.queue << HeldFrame{data.clone(), item}
		s.bytes += data.len
		s.gate.unlock()
		return
	}
	s.busy = true
	s.gate.unlock()
	mut ok := true
	s.forward(data.clone()) or { ok = false }
	s.gate.lock()
	s.busy = false
	if ok {
		s.sent << item
		s.bytes += data.len
	}
	s.gate.unlock()
	if !ok { return error(frame_refused) }
}

pub fn (l RecordedLink) release() ! {
	l.drain(true, 0)!
}

pub fn (l RecordedLink) release_count(count int) ! {
	l.drain(false, count)!
}

// No callback runs under the link lock. Only the acknowledged prefix
// leaves the queue. Retrying a failed release starts at the failed item.
fn (l RecordedLink) drain(all bool, count int) ! {
	mut s := l.state
	s.gate.lock()
	n := contracts.frame_release(!s.busy, s.queue.len, count, all)
	if n < 0 {
		s.gate.unlock()
		return error(frame_busy)
	}
	s.busy = true
	batch := s.queue[..n].clone()
	s.gate.unlock()
	mut accepted := 0
	for item in batch {
		s.forward(item.data.clone()) or { break }
		accepted++
	}
	s.gate.lock()
	defer { s.gate.unlock() }
	s.busy = false
	remaining := contracts.frame_remaining(s.queue.len, n, accepted)
	if remaining < 0 { return error(frame_refused) }
	for i in 0 .. accepted { s.sent << batch[i].observed }
	s.queue = s.queue[accepted..].clone()
	if remaining == 0 {
		s.armed = false
		s.text = ''
	}
	if accepted != n { return error(frame_refused) }
}
