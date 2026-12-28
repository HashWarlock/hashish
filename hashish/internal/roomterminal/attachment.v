module roomterminal

// One attachment on one owner loop. Only the trusted host supplies a
// target, grant, renderer and keyboard. Output has no path to the input
// callbacks. Never write an untrusted terminal stream directly to a TTY.
import hashish.internal.contracts
import hashish.internal.model { valid_principal }
import hashish.internal.roomfs
import time

const terminal_unavailable = 'Terminal attachment unavailable'

pub struct TerminalTarget {
pub:
	principal string
	product   string
	room      string
	terminal  string
}

pub struct TerminalGrant {
pub:
	read    bool
	use     bool
	expires i64 // exclusive Unix milliseconds
}

// A trusted terminal parser receives reset, bytes, restored and size.
// Bytes are arbitrary binary slices. UTF-8 and escapes can span slices.
pub struct TerminalStep {
pub:
	kind    string
	columns int
	rows    int
	bytes   []u8
}

pub struct TerminalHost {
pub:
	target      TerminalTarget
	authorize   fn (TerminalTarget) TerminalGrant @[required]
	apply       fn (TerminalStep) !               @[required]
	draw        fn () !     @[required]
	acknowledge fn (int) !  @[required]
	send        fn ([]u8) ! @[required]
	clear       fn ()       @[required]
}

@[noinit]
pub struct TerminalAttachment {
	state &AttachmentState
}

struct AttachmentState {
	host TerminalHost
	wall fn () i64 @[required]
	mono fn () i64 @[required]
mut:
	use      bool
	expires  i64
	checked  i64
	last_ns  i64
	busy     bool
	closed   bool
	cleared  bool
	started  bool
	restored bool
	keyboard TerminalKeyboard
	queue    []TerminalStep
	head     int
	offset   int
	pending  int
	due      int
	since    i64
}

fn terminal_monotonic() i64 {
	return i64(time.sys_mono_now())
}

pub fn attach_terminal(host TerminalHost) !TerminalAttachment {
	return attach_with_clocks(host, action_wall, terminal_monotonic)!
}

fn attach_with_clocks(host TerminalHost, wall fn () i64, mono fn () i64) !TerminalAttachment {
	t := host.target
	if !valid_principal(t.principal) || !roomfs.valid_product(t.product)
		|| !roomfs.valid_room(t.room) || !roomfs.valid_room(t.terminal) {
		return error(terminal_unavailable)
	}
	grant := host.authorize(t)
	now := wall()
	if !grant.read || now <= 0 || grant.expires <= now { return error(terminal_unavailable) }
	return TerminalAttachment{&AttachmentState{
		host:    host
		wall:    wall
		mono:    mono
		use:     grant.use
		expires: grant.expires
		checked: now
	}}
}

fn (mut r AttachmentState) check(typing bool) ! {
	if r.closed { return error(terminal_unavailable) }
	grant := r.host.authorize(r.host.target)
	now := r.wall()
	r.expires = contracts.consent_deadline(r.checked, now, r.expires, grant.expires)
	r.checked = now
	if !contracts.terminal_grant(grant.read, r.use, grant.use, typing, r.restored,
		!r.closed && r.expires > 0) {
		return error(terminal_unavailable)
	}
}

fn (mut r AttachmentState) clock() !i64 {
	now := r.mono()
	if now < r.last_ns { return error(terminal_unavailable) }
	r.last_ns = now
	return now
}

fn (mut r AttachmentState) discard() {
	r.queue = []TerminalStep{}
	r.pending = 0
	r.head = 0
	r.offset = 0
	r.keyboard = TerminalKeyboard{}
	r.restored = false
}

fn (mut r AttachmentState) retire() {
	r.closed = true
	if r.busy || r.cleared { return }
	r.cleared = true
	r.discard()
	r.due = 0
	r.host.clear()
}

fn (mut r AttachmentState) enter() ! {
	if r.closed || r.busy { return error(terminal_unavailable) }
	r.busy = true
	r.check(false) or {
		r.busy = false
		r.retire()
		return error(terminal_unavailable)
	}
}

fn (mut r AttachmentState) leave(ok bool) {
	r.busy = false
	if !ok || r.closed { r.retire() }
}

// Close is idempotent, including from a callback. The owner must close
// the old handle before installing a new socket. No debt crosses handles.
pub fn (s TerminalAttachment) close() {
	mut r := s.state
	r.retire()
}

pub fn (s TerminalAttachment) closed() bool {
	return s.state.closed
}

// Terminal field and key events only come from the trusted UI. A watcher
// or a view still waiting for its screen never buffers attempted input.
pub fn (s TerminalAttachment) input(event TerminalEvent) !TerminalInputResult {
	mut r := s.state
	r.enter()!
	mut ok := false
	defer { r.leave(ok) }
	if !r.use || !r.restored {
		ok = true
		return TerminalInputResult{ clear: true }
	}
	edit := r.keyboard.edit(event)!
	if edit.data.len > 0 {
		r.check(true)!
		r.host.send(edit.data) or { return error(terminal_unavailable) }
		if r.closed { return error(terminal_unavailable) }
	}
	ok = true
	return TerminalInputResult{ handled: edit.handled, clear: edit.clear, sent: edit.data.len }
}
