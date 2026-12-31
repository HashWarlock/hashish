module roomterminal

// Trusted owner of an existing program. Port of Roam terminals/running.ts
// and host.ts (MIT, docs/vroom/PI-LICENSE). This object never starts a
// shell. A single owner loop serializes program, device and viewer events.
import hashish.internal.contracts
import hashish.internal.roomfs

pub struct TerminalMachine {
pub:
	product   string
	room      string
	terminal  string
	authorize fn (TerminalTarget) TerminalGrant @[required]
	// A trusted headless parser consumes reset, bytes and size. Only
	// live bytes may return a reply to the running program.
	apply    fn (TerminalStep) ![]u8 @[required]
	snapshot fn () ![]u8             @[required]
	write    fn ([]u8) !             @[required]
	resize   fn (int, int) !         @[required]
	// Release the emulator. True also removes the machine terminal.
	finish fn (bool) @[required]
}

@[noinit]
pub struct TerminalProgram {
	state &ProgramState
}

// One incarnation of the connection to the machine. Late data and exit
// messages from a detached feed must never reach a replacement.
@[noinit]
pub struct TerminalFeed {
	state &ProgramState
	token i64
}

struct HeldKey {
	owner i64
	data  []u8
}

struct ProgramState {
	machine TerminalMachine
	wall    fn () i64 @[required]
mut:
	ring       TerminalRing
	viewers    map[i64]&ProgramViewer
	last_id    i64
	driver     i64
	drive      i64
	feed       i64
	recovering bool
	page_fg    int = 0xe6e6e6
	page_bg    int = 0x141414
	next       i64
	live_from  i64
	attached   bool
	columns    int
	rows       int
	held       []HeldKey
	first      int
	pending    int
	busy       bool
	closed     int
	finished   bool
	ended      bool
	known      bool
	exit_code  int
}

pub fn terminal_program(machine TerminalMachine) !TerminalProgram {
	return program_with_clock(machine, action_wall)!
}

fn program_with_clock(machine TerminalMachine, wall fn () i64) !TerminalProgram {
	if !roomfs.valid_product(machine.product) || !roomfs.valid_room(machine.room)
		|| !roomfs.valid_room(machine.terminal) {
		return error(terminal_unavailable)
	}
	return TerminalProgram{&ProgramState{
		machine: machine
		wall:    wall
		ring:    TerminalRing{ buffer: []u8{len: 1048576} }
	}}
}

fn (mut r ProgramState) enter() ! {
	if r.closed != 0 || r.busy { return error(terminal_unavailable) }
	r.busy = true
}

fn (mut r ProgramState) leave() {
	r.busy = false
	if r.closed != 0 && !r.finished {
		r.finished = true
		r.attached = false
		r.held = []
		r.pending = 0
		r.first = 0
		r.ring = TerminalRing{}
		for _, mut v in r.viewers {
			v.retire(r.closed)
		}
		r.viewers.clear()
		r.machine.finish(r.closed == 4404)
	}
}

fn (mut r ProgramState) halt(removed bool) {
	if r.closed == 0 {
		r.closed = contracts.tty_finish(removed, !removed, r.ended)
		if !r.busy { r.leave() }
	}
}

// End this owner without killing the program. The next owner must
// reconstruct the screen from the machine's retained bytes.
pub fn (p TerminalProgram) release() {
	mut r := p.state
	r.halt(false)
}

// Only the trusted host holds the program handle, never the viewer.
pub fn (p TerminalProgram) close() {
	mut r := p.state
	r.halt(true)
}

pub fn (p TerminalProgram) next_offset() i64 {
	return p.state.next
}

// Attach using the machine's first available offset and the exclusive
// end of its replay. A continued feed preserves a resize made offline.
pub fn (p TerminalProgram) connect(start i64, live_from i64, columns int, rows int) !TerminalFeed {
	mut r := p.state
	r.enter()!
	defer { r.leave() }
	mode := contracts.tty_reconnect(r.feed > 0, r.next, start, live_from)
	token := contracts.tty_epoch(r.feed)
	if r.ended || r.attached || mode < 0 || token == 0 || !contracts.terminal_size(columns, rows) {
		return error(terminal_unavailable)
	}
	r.feed = token
	r.live_from = live_from
	r.attached = true
	if mode == 1 {
		r.columns, r.rows = columns, rows
		r.next = start
		r.parse(TerminalStep{ kind: 'reset', columns: columns, rows: rows }, true)!
		for id in r.viewers.keys() {
			mut v := r.viewers[id] or { continue }
			if r.check(mut v, false) { r.resync(mut v) }
		}
	} else if r.columns != columns || r.rows != rows {
		r.sync_size()!
	}
	r.resume_input()!
	if !r.active(token) { return error(terminal_unavailable) }
	return TerminalFeed{r, token}
}

fn (r &ProgramState) active(token i64) bool {
	return contracts.tty_feed(r.attached, r.feed, token, r.ended, r.closed != 0)
}

fn (mut r ProgramState) transmit(data []u8) ! {
	if !r.active(r.feed) { return error(terminal_unavailable) }
	r.machine.write(data) or {
		// An ambiguous write must never be retried automatically.
		r.attached = false
		return error(terminal_unavailable)
	}
	if r.closed != 0 { return error(terminal_unavailable) }
}

fn (mut r ProgramState) parse(step TerminalStep, silent bool) ! {
	if r.closed != 0 { return error(terminal_unavailable) }
	reply := r.machine.apply(step) or {
		r.halt(false)
		return error(terminal_unavailable)
	}
	if r.closed != 0 { return error(terminal_unavailable) }
	if !silent && reply.len > 0 {
		if reply.len > 65536 {
			r.halt(false)
			return error(terminal_unavailable)
		}
		r.transmit(reply) or {
			// Parser state advanced without a committed offset. Rebuild
			// from the machine instead of answering this query again.
			r.halt(false)
			return error(terminal_unavailable)
		}
	}
}

fn (mut r ProgramState) sync_size() ! {
	if !r.active(r.feed) { return error(terminal_unavailable) }
	r.machine.resize(r.columns, r.rows) or {
		r.attached = false
		return error(terminal_unavailable)
	}
	if r.closed != 0 { return error(terminal_unavailable) }
}

// Return the count of new bytes, excluding retransmitted prefixes.
pub fn (f TerminalFeed) output(offset i64, data []u8) !int {
	mut r := f.state
	r.enter()!
	defer { r.leave() }
	if !r.active(f.token) { return error(terminal_unavailable) }
	drop := contracts.tty_prefix(offset, data.len, r.next)
	if drop < 0 { return error(terminal_unavailable) }
	at := offset + drop
	fresh := data[int(drop)..]
	if fresh.len == 0 { return 0 }
	silent := contracts.tty_prefix(at, fresh.len, r.live_from)
	if silent < 0 { return error(terminal_unavailable) }
	if silent > 0 {
		r.parse(TerminalStep{ kind: 'bytes', bytes: fresh[..int(silent)] }, true)!
	}
	if silent < fresh.len {
		r.parse(TerminalStep{ kind: 'bytes', bytes: fresh[int(silent)..] }, false)!
	}
	r.ring.skip(at)
	r.ring.append(fresh)!
	r.next = r.ring.end
	// Copy once for all queues. Each viewer takes its own copy on poll.
	packet := fresh.clone()
	for id in r.viewers.keys() {
		mut v := r.viewers[id] or { continue }
		if !r.check(mut v, false) { continue }
		allowed := v.window.output(packet.len) or {
			r.drop(mut v, 1012)
			continue
		}
		if allowed { r.deliver(mut v, TerminalDelivery{ kind: 'output', data: packet }) }
	}
	r.alone()
	return fresh.len
}

pub fn (f TerminalFeed) detach() ! {
	mut r := f.state
	r.enter()!
	defer { r.leave() }
	if !r.active(f.token) { return error(terminal_unavailable) }
	r.attached = false
}

// An ended program retains its last screen. Even a viewer that skipped
// output receives a final snapshot before the exit message.
pub fn (f TerminalFeed) end(exit_code ?int) ! {
	mut r := f.state
	r.enter()!
	defer { r.leave() }
	if !r.active(f.token) { return error(terminal_unavailable) }
	r.finish_feed(exit_code)
}

fn (mut r ProgramState) finish_feed(exit_code ?int) {
	r.ended = true
	r.attached = false
	r.driver = 0
	if code := exit_code {
		r.known = true
		r.exit_code = code
	}
	for id in r.viewers.keys() {
		mut v := r.viewers[id] or { continue }
		if !r.check(mut v, false) { continue }
		if v.window.behind() { r.resync(mut v) }
		r.deliver(mut v, r.exit_event())
	}
}

fn (r &ProgramState) exit_event() TerminalDelivery {
	return TerminalDelivery{ kind: 'ended', known: r.known, exit_code: r.exit_code }
}
