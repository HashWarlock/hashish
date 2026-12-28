module roombridge

// One authenticated connection on one owner loop. The host never reads a
// principal, a product or an origin from the peer's message. See
// spec/reference-host.ts and transport.ts (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, str_field, valid_principal }
import hashish.internal.roomfs
import time

pub struct Binding {
pub:
	principal string
	product   string
	room      string
	origin    string
	authorize fn (string, string, string, string) i64 @[required]
}

struct Lease {
	binding Binding
mut:
	busy    bool
	closed  bool
	expires i64 = max_i64
	checked i64
}

pub fn valid_origin(origin string) bool {
	if !origin.starts_with('https://') || origin.len > 512 { return false }
	parts := origin[8..].split(':')
	if parts.len > 2 || parts[0] == '' || parts[0].len > 253 { return false }
	if parts.len == 2 && (parts[1].len > 5 || parts[1].int() < 1 || parts[1].int() > 65535 || parts[1].int().str() != parts[1]) {
		return false
	}
	for label in parts[0].split('.') {
		if label.len < 1 || label.len > 63 || label.starts_with('-') || label.ends_with('-')
			|| !label.bytes().all(it.is_digit() || (it >= `a` && it <= `z`) || it == `-`) {
			return false
		}
	}
	return true
}

fn lease(b Binding) !&Lease {
	if !valid_principal(b.principal) || !roomfs.valid_product(b.product) || !roomfs.valid_room(b.room) || !valid_origin(b.origin) {
		return error(unavailable)
	}
	mut l := &Lease{ binding: b, checked: time.now().unix_milli() }
	l.require()!
	return l
}

fn (mut l Lease) require() ! {
	if l.busy || l.closed { return error(unavailable) }
	l.busy = true
	defer { l.busy = false }
	b := l.binding
	expiry := b.authorize(b.principal, b.product, b.room, b.origin)
	now := time.now().unix_milli()
	l.expires = contracts.consent_deadline(l.checked, now, l.expires, expiry)
	l.checked = now
	if l.expires == 0 || l.closed {
		l.closed = true
		return error(unavailable)
	}
}

struct Handshake {
mut:
	covered    bool = true
	signed_out bool
	asked      i64
	latest     i64
	sequence   i64
}

fn (mut h Handshake) depart() {
	h.covered = true
	h.asked = 0
	h.latest = 0
}

fn (mut h Handshake) take(event string, r Reading) string {
	if h.signed_out { return '' }
	if event == 'page' {
		if r.status == 'foreign' { h.depart() }
		if r.status != 'take' { return '' }
		match r.kind {
			'bye' { h.depart() }
			'ready' {
				if contracts.bridge_ack(h.asked, r.seq, h.signed_out) {
					h.covered = false
					h.asked = 0
				}
			}
			'signedOut' {
				if contracts.bridge_ack(h.latest, r.seq, h.signed_out) {
					h.signed_out = true
					h.covered = true
				}
			}
			else {}
		}
		if r.kind != 'hello' { return '' }
	} else if event !in ['commit', 'values-changed'] {
		return ''
	}
	n := contracts.bridge_next(h.sequence, h.signed_out)
	if n == 0 {
		h.depart()
		h.signed_out = true
		return ''
	}
	h.sequence = n
	if event == 'values-changed' { return 'values' }
	h.asked = n
	h.latest = n
	h.covered = true
	return 'hello'
}

pub struct HostBatch {
pub:
	view    View
	covered bool
	effects []Effect
	frames  []string
	route   string
	entry   string
	status  string
}

@[noinit]
pub struct Host {
	lease &Lease
	state &HostState
}

struct HostState {
mut:
	handshake Handshake
	window    Window
	values    string
}

const initial_values = '{"insets":{"top":0,"bottom":0,"left":0,"right":0},"regions":[],"titlebarArea":{"x":0,"y":0,"width":0,"height":0}}'

pub fn new_host(binding Binding, route string) !Host {
	l := lease(binding)!
	mut state := &HostState{ values: initial_values }
	state.window.learn(route)
	return Host{l, state}
}

fn framed(data string) string {
	return '{"channel":"pi-host","message":' + data + '}'
}

fn (s &HostState) result(status string, out []Effect, send string, route string, entry string) HostBatch {
	mut frames := []string{}
	if send != '' {
		caps := if send == 'hello' { ',"capabilities":["route","signIn"]' } else { '' }
		frames << framed('{"version":1,"kind":"${send}","sequence":${s.handshake.sequence},"values":${s.values}${caps}}')
	}
	return HostBatch{
		view:    s.window.view()
		covered: s.handshake.covered || s.window.state != 'shown'
		effects: out
		frames:  frames
		status:  status
		route:   route
		entry:   entry
	}
}

pub fn (h Host) close() {
	mut l := h.lease
	l.closed = true
	mut s := h.state
	s.handshake.depart()
	s.window = Window{}
	s.values = initial_values
}

// The host reports trusted browser events only. ready and signedOut
// must pass sequence validation in receive, never this method.
pub fn (h Host) observe(e WindowEvent) !HostBatch {
	mut l := h.lease
	l.require()!
	if e.kind in ['ready', 'signedOut'] { return error(unavailable) }
	mut s := h.state
	was_shown := s.window.state == 'shown'
	out := s.window.take(e)
	if out.any(it.kind in ['giveAgain', 'reload', 'recreate', 'load', 'open']) || e.kind == 'committed' {
		s.handshake.depart()
	}
	if (e.kind == 'signInStarted' && out.any(it.kind == 'ask'))
		|| (e.kind == 'committed' && s.window.state == 'loading') {
		s.handshake.signed_out = false
	}
	if s.window.state == 'signedOut' { s.handshake.signed_out = true }
	send := if out.any(it.kind == 'hello') { s.handshake.take('commit', Reading{}) } else { '' }
	if e.kind == 'showAnyway' && !was_shown && s.window.state == 'shown' && !s.handshake.signed_out && s.handshake.latest > 0 {
		s.handshake.covered = false
	}
	return s.result('take', out, send, '', '')
}

pub fn (h Host) metrics(raw string) !HostBatch {
	mut l := h.lease
	l.require()!
	if raw.len > 65536 { return error(unavailable) }
	v := chord.read_link_json(raw.bytes()) or { return error(unavailable) }
	if !values(v) || !same_base(v, l.binding.origin) { return error(unavailable) }
	mut s := h.state
	s.values = encode(v)
	send := s.handshake.take('values-changed', Reading{})
	return s.result('take', [], send, '', '')
}

pub fn (h Host) receive(origin string, main_frame bool, raw string) !HostBatch {
	mut l := h.lease
	l.require()!
	mut s := h.state
	r := envelope(raw, true, !s.handshake.signed_out, !l.closed, origin == l.binding.origin, main_frame)
	covered := s.handshake.covered
	send := s.handshake.take('page', r)
	mut out := []Effect{}
	if covered && !s.handshake.covered { out = s.window.take(WindowEvent{ kind: 'ready' }) }
	if r.kind == 'signedOut' && s.handshake.signed_out {
		out = s.window.take(WindowEvent{ kind: 'signedOut' })
	}
	if r.kind == 'route' && s.handshake.latest > 0 && !s.handshake.signed_out {
		key := str_field(r.msg, 'key')
		if !restorable(key) { return s.result('report', out, send, '', '') }
		s.window.learn(key)
		return s.result('take', out, send, key, str_field(r.msg, 'entry'))
	}
	return s.result(r.status, out, send, '', '')
}

pub fn (h Host) navigate(key string, entry string) !string {
	mut l := h.lease
	l.require()!
	s := h.state
	if s.handshake.covered || s.handshake.signed_out || s.window.state != 'shown'
		|| entry !in ['push', 'replace'] || !restorable(key) {
		return error(unavailable)
	}
	return framed('{"version":1,"kind":"navigate","key":' + encode(key) + ',"entry":"' + entry + '"}')
}
