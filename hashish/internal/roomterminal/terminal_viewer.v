module roomterminal

// The grant and queue are local to one authenticated socket. Based on
// Roam terminals/viewer.ts and attach.ts (MIT, docs/vroom/PI-LICENSE).
import hashish.internal.contracts
import hashish.internal.model { valid_principal }

pub struct TerminalDelivery {
pub:
	kind      string
	data      []u8
	columns   int
	rows      int
	drive     i64
	known     bool
	exit_code int
}

pub struct TerminalBatch {
pub:
	events []TerminalDelivery
	code   int
}

@[noinit]
pub struct TerminalViewer {
	state &ProgramState
	view  &ProgramViewer
}

struct ProgramViewer {
	id     i64
	target TerminalTarget
	use    bool
mut:
	checked i64
	expires i64
	code    int
	window  TerminalWindow
	queue   []TerminalDelivery
	pending int
}

fn (mut v ProgramViewer) retire(code int) {
	if v.code == 0 { v.code = code }
	v.queue = []
	v.pending = 0
	v.window = TerminalWindow{}
}

fn (mut r ProgramState) drop(mut v ProgramViewer, code int) {
	v.retire(code)
	r.viewers.delete(v.id)
	r.forget(v.id)
	if r.driver == v.id { r.driver = 0 }
}

// Never let a change back to the initial grant revive a retired handle.
fn (mut r ProgramState) check(mut v ProgramViewer, failed bool) bool {
	if v.code != 0 || r.closed != 0 { return false }
	grant := if failed { TerminalGrant{} } else { r.machine.authorize(v.target) }
	if v.code != 0 || r.closed != 0 { return false }
	now := r.wall()
	v.expires = contracts.consent_deadline(v.checked, now, v.expires, grant.expires)
	v.checked = now
	code := contracts.tty_access(grant.read, v.use, grant.use, v.expires > 0, failed)
	if code != 0 { r.drop(mut v, code) }
	return code == 0
}

fn (mut r ProgramState) deliver(mut v ProgramViewer, event TerminalDelivery) {
	if v.code != 0 || r.closed != 0 { return }
	if !contracts.terminal_capacity(v.queue.len, v.pending, event.data.len, false) {
		r.drop(mut v, 1012)
		return
	}
	v.pending += event.data.len
	v.queue << event
}

fn (mut r ProgramState) resync(mut v ProgramViewer) {
	if !r.check(mut v, false) { return }
	data := r.machine.snapshot() or {
		r.drop(mut v, 1012)
		return
	}
	if !r.check(mut v, false) { return }
	v.window.snapshot(data.len) or {
		r.drop(mut v, 1012)
		return
	}
	r.deliver(mut v, TerminalDelivery{ kind: 'snapshot', columns: r.columns, rows: r.rows, data: data.clone() })
}

fn (mut r ProgramState) drive_view(mut v ProgramViewer, typing bool) {
	if !contracts.tty_take_drive(!r.ended && r.closed == 0 && v.code == 0, v.use,
		typing, r.viewers.len == 1, r.driver == 0, r.driver == v.id) {
		return
	}
	next := contracts.tty_epoch(r.drive)
	if next == 0 {
		r.drop(mut v, 1012)
		return
	}
	if mut old := r.viewers[r.driver] {
		r.deliver(mut old, TerminalDelivery{ kind: 'driving' })
	}
	r.driver = v.id
	r.drive = next
	r.deliver(mut v, TerminalDelivery{ kind: 'driving', drive: next })
}

fn (mut r ProgramState) alone() {
	if r.closed != 0 || r.ended || r.driver != 0 || r.viewers.len != 1 { return }
	mut v := r.viewers[r.viewers.keys()[0]] or { return }
	if r.check(mut v, false) { r.drive_view(mut v, false) }
}

// The principal is supplied by the signed-in host, never by the peer.
// A read-only attachment may observe and acknowledge but cannot drive.
pub fn (p TerminalProgram) watch(principal string) !TerminalViewer {
	return p.watch_mode(principal, 0)!
}

// A pane with a resolved access level requires an exact match before
// snapshot or driver election. Detached sockets still use watch().
fn (p TerminalProgram) watch_mode(principal string, mode int) !TerminalViewer {
	mut r := p.state
	r.enter()!
	defer { r.leave() }
	id := contracts.tty_epoch(r.last_id)
	if !valid_principal(principal) || r.feed == 0 || r.viewers.len >= 64 || id == 0 {
		return error(terminal_unavailable)
	}
	target := TerminalTarget{ principal: principal, product: r.machine.product, room: r.machine.room, terminal: r.machine.terminal }
	grant := r.machine.authorize(target)
	now := r.wall()
	if !grant.read || now <= 0 || grant.expires <= now || r.closed != 0
		|| (mode != 0 && !contracts.pane_bind(mode, true, grant.use)) {
		return error(terminal_unavailable)
	}
	mut v := &ProgramViewer{ id: id, target: target, use: grant.use, checked: now, expires: grant.expires }
	r.last_id = id
	r.viewers[id] = v
	r.resync(mut v)
	if r.ended {
		r.deliver(mut v, r.exit_event())
	} else {
		r.alone()
	}
	if v.code != 0 || r.closed != 0 { return error(terminal_unavailable) }
	return TerminalViewer{r, v}
}

// Check on grant notifications and idle deadlines. A failed watch
// requires a new connection even if the last available grant was good.
pub fn (s TerminalViewer) refresh(watch_failed bool) !int {
	mut r := s.state
	mut v := s.view
	if v.code != 0 { return v.code }
	r.enter()!
	defer { r.leave() }
	if !r.check(mut v, watch_failed) { r.alone() }
	return if r.closed != 0 { r.closed } else { v.code }
}

pub fn (s TerminalViewer) disconnect() {
	mut r := s.state
	mut v := s.view
	if v.code != 0 { return }
	r.drop(mut v, 1000)
	if !r.busy && r.closed == 0 {
		r.busy = true
		r.alone()
		r.leave()
	}
}

// Drain once after a fresh grant check. A normal end includes the last
// screen. A denial, disconnect, restart or removal exposes no queued data.
pub fn (s TerminalViewer) poll() !TerminalBatch {
	mut r := s.state
	mut v := s.view
	if v.code != 0 { return TerminalBatch{ code: v.code } }
	r.enter()!
	defer { r.leave() }
	if !r.check(mut v, false) {
		r.alone()
		return TerminalBatch{ code: if r.closed != 0 { r.closed } else { v.code } }
	}
	mut events := []TerminalDelivery{cap: v.queue.len}
	for e in v.queue { events << TerminalDelivery{ ...e, data: e.data.clone() } }
	v.queue = []
	v.pending = 0
	code := contracts.tty_finish(false, false, r.ended)
	if code != 0 { r.drop(mut v, code) }
	return TerminalBatch{ events: events, code: code }
}

pub fn (s TerminalViewer) history(cursor i64) !TerminalHistory {
	mut r := s.state
	mut v := s.view
	r.enter()!
	defer { r.leave() }
	if !r.check(mut v, false) {
		r.alone()
		return error(terminal_unavailable)
	}
	return r.ring.since(cursor)!
}

pub fn (s TerminalViewer) acknowledge(bytes i64) ! {
	mut r := s.state
	mut v := s.view
	r.enter()!
	defer { r.leave() }
	if !r.check(mut v, false) {
		r.alone()
		return error(terminal_unavailable)
	}
	if v.window.acknowledge(bytes)! && !r.ended { r.resync(mut v) }
	if v.code != 0 || r.closed != 0 { return error(terminal_unavailable) }
}

pub fn (s TerminalViewer) resize(drive i64, columns int, rows int) !bool {
	mut r := s.state
	mut v := s.view
	r.enter()!
	defer { r.leave() }
	if !contracts.terminal_size(columns, rows) { return error(terminal_unavailable) }
	if !r.check(mut v, false) {
		r.alone()
		return false
	}
	if !contracts.tty_resize(!r.ended, v.use, r.driver == v.id, r.drive, drive,
		r.columns != columns || r.rows != rows) {
		return false
	}
	r.parse(TerminalStep{ kind: 'size', columns: columns, rows: rows }, true)!
	r.columns, r.rows = columns, rows
	for id in r.viewers.keys() {
		mut peer := r.viewers[id] or { continue }
		r.deliver(mut peer, TerminalDelivery{ kind: 'size', columns: columns, rows: rows })
	}
	if r.attached && r.check(mut v, false) { r.sync_size()! }
	r.alone()
	return v.code == 0 && r.closed == 0
}
