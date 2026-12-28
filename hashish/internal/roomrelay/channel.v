module roomrelay

// One fixed WebSocket pair per channel, after admission. Port of Pi's
// radius/remote-socket.ts, MIT, docs/vroom/PI-LICENSE.
import encoding.utf8
import hashish.internal.contracts

@[noinit]
pub struct Channel {
	state &State
	pipe  &Pipe
}

struct Flow {
mut:
	pending int
	paused  bool
}

struct Pipe {
	id         string
	generation i64
	row        RelayMember
mut:
	expires  i64
	refusal  int = 1011
	paired   bool
	code     int
	outbound Flow
	inbound  Flow
}

fn (mut s State) retire(mut c Pipe, code int) {
	if c.code != 0 { return }
	c.code = contracts.relay_close(code)
	c.paired = false
	c.outbound = Flow{}
	c.inbound = Flow{}
	s.channels.delete(c.id)
	s.host.closed(c.id, c.code)
}

fn (mut s State) active(mut c Pipe) bool {
	if c.code != 0 || !s.live(c.generation) { return false }
	if c.row.kind != 'owner' {
		row := s.people[c.row.kind + '/' + c.row.subject] or { return false }
		if row != c.row { return false }
	}
	expiry := s.grant(c.row.principal, 'read')
	before := s.checked
	if !s.live(c.generation) || c.code != 0 { return false }
	c.expires = contracts.consent_deadline(before, s.checked, c.expires, expiry)
	return c.expires > 0
}

pub fn (ch Channel) code() int {
	return ch.pipe.code
}

pub fn (ch Channel) close(code int) {
	mut s := ch.state
	mut c := ch.pipe
	if c.code != 0 { return }
	was_busy := s.busy
	s.busy = true
	s.retire(mut c, code)
	if !was_busy { s.leave() }
}

// True means pause this source. Preserve text and binary frame boundaries.
// A failed send is ambiguous and never automatically retried.
pub fn (ch Channel) forward(to_relay bool, data []u8, binary bool) !bool {
	mut s := ch.state
	mut c := ch.pipe
	s.enter()!
	defer { s.leave() }
	allowed := s.active(mut c)
	mut flow := if to_relay { c.outbound } else { c.inbound }
	total := contracts.relay_send(c.code == 0, allowed, c.paired, flow.paused, flow.pending, data.len)
	if total < 0 || (!binary && !utf8.validate_str(data.bytestr())) {
		s.retire(mut c, if !allowed { 1008 } else { 1011 })
		return error(unavailable)
	}
	flow.pending = total
	flow.paused = contracts.terminal_flow(flow.paused, total) == 1
	if to_relay { c.outbound = flow } else { c.inbound = flow }
	s.host.send(c.id, to_relay, data.clone(), binary) or {
		s.retire(mut c, 1011)
		return error(unavailable)
	}
	if c.code != 0 || s.signed_out || !s.enabled { return error(unavailable) }
	return flow.paused
}

// Only the trusted transport may report a completed byte count. The
// two directions are independent. True means resume this source.
pub fn (ch Channel) completed(to_relay bool, bytes int) !bool {
	mut s := ch.state
	mut c := ch.pipe
	s.enter()!
	defer { s.leave() }
	if !s.active(mut c) {
		s.retire(mut c, 1008)
		return error(unavailable)
	}
	mut flow := if to_relay { c.outbound } else { c.inbound }
	left := contracts.relay_credit(flow.pending, bytes)
	if left < 0 {
		s.retire(mut c, 1011)
		return error(unavailable)
	}
	resume := contracts.terminal_flow(flow.paused, left) == 2
	flow.pending = left
	if resume { flow.paused = false }
	if to_relay { c.outbound = flow } else { c.inbound = flow }
	return resume
}
