module roomterminal

// Pi TerminalHost reattach, packages/env/src/terminal.ts (MIT,
// docs/vroom/PI-LICENSE). The transport routes this request's frames
// to accept. Host restart starts at zero. A reconnect in the same
// program continues at the emulator's offset, never the worker's cursor.
import hashish.internal.contracts
import hashish.internal.model
import json2

@[noinit]
pub struct KeptReplay {
	state &ReplayState
}

struct ReplayState {
	host    &MachineIndex
	store   TerminalStore
	program TerminalProgram
	source  TerminalSource
mut:
	closed bool
	busy   bool
	id     i64
	epoch  i64
	from   i64
	delay  int
	due    i64
	permit WindowPermit
	feed   ?TerminalFeed
}

pub fn (h KeptHost) recovery(room string, id string, program TerminalProgram) !KeptReplay {
	m := h.state
	machine := program.state.machine
	if m.closed || machine.product != m.config.product || machine.room != room || machine.terminal != id {
		return error(store_refused)
	}
	for store in m.stores {
		if store.scope.room != room { continue }
		source := store.restore_window(id)!
		if source.window.machine != m.config.machine { return error(store_refused) }
		return KeptReplay{&ReplayState{ host: m, store: store, program: program, source: source }}
	}
	return error(store_refused)
}

pub fn (replay KeptReplay) request() ![]u8 {
	mut r := replay.state
	mut m := r.host
	if r.closed || r.busy || r.id != 0 || m.serving || m.busy || m.closed || m.request >= 4294967295
		|| r.program.state.closed != 0 || r.program.state.ended || r.program.state.attached || r.program.state.recovering
		|| m.tick()! < r.due {
		return error(store_refused)
	}
	r.busy = true
	m.busy = true
	defer {
		r.busy = false
		m.busy = false
	}
	source := r.store.restore_window(r.source.window.terminal)!
	if source.kept != r.source.kept || source.window.machine != m.config.machine
		|| source.window.opened != r.source.window.opened {
		return error(store_refused)
	}
	r.permit = r.store.ticket('restore', source.window)!
	mut program := r.program.state
	if m.closed || r.closed || program.closed != 0 || program.attached || program.ended
		|| program.busy || program.recovering {
		return error(store_refused)
	}
	r.epoch = program.feed
	r.from = r.program.next_offset()
	m.request++
	packet := kept_encode(1, m.request, {
		'op':    json2.Any('ptyAttach')
		'scope': json2.Any(m.scope)
		'id':    json2.Any(source.kept)
		'from':  json2.Any(r.from)
	}, [])!
	r.id = m.request
	program.recovering = true
	return packet
}

fn (mut r ReplayState) drop_feed() {
	if r.id != 0 {
		mut p := r.program.state
		p.recovering = false
	}
	if f := r.feed { f.detach() or {} }
	r.feed = none
	r.id = 0
}

// Losing a connection detaches the feed. It never kills a machine
// program. The transport may supply a fresh synchronized connection.
fn (mut r ReplayState) retry() !int {
	r.drop_feed()
	mut m := r.host
	if r.closed || m.closed { return error(store_refused) }
	now := m.tick()!
	r.delay = contracts.kept_retry(r.delay)
	if now > 9007199254740991 - r.delay { return error(store_refused) }
	r.due = now + r.delay
	return r.delay
}

pub fn (replay KeptReplay) lost() !int {
	mut r := replay.state
	if r.busy || r.id == 0 { return error(store_refused) }
	return r.retry()!
}

pub fn (replay KeptReplay) retry_at() i64 {
	return replay.state.due
}

// Send the cancellation, when present, only to this attempt's channel.
pub fn (replay KeptReplay) stop() ![]u8 {
	mut r := replay.state
	id := r.id
	r.closed = true
	r.drop_feed()
	if id == 0 { return []u8{} }
	return kept_encode(5, id, {}, [])!
}

fn (mut r ReplayState) finish(code ?int) ! {
	mut p := r.program.state
	p.enter()!
	defer { p.leave() }
	if f := r.feed {
		if !p.active(f.token) { return error(store_refused) }
	} else if p.feed != r.epoch || p.attached || p.ended {
		return error(store_refused)
	}
	id := r.source.window.terminal
	mut db := r.store.database(false, true)!
	defer { db.close() }
	row := window_find(db, r.store.scope.room, id)!
	if row.pending || row.kept != r.source.kept || row.row.opened != r.source.window.opened
		|| row.row.machine != r.source.window.machine {
		return error(store_refused)
	}
	permit := r.store.ticket('end', row.row)!
	if row.row.ended < 0 {
		value := if n := code { n.str() } else { '' }
		window_write(db, 'UPDATE windows SET ended=?,code=? WHERE room=? AND id=? AND ended=-1',
			[permit.started.str(), value, r.store.scope.room, id])!
	}
	if r.closed || r.host.closed || p.closed != 0 || !r.store.current(r.permit) {
		return error(store_refused)
	}
	r.store.finish(db, permit)!
	r.closed = true
	p.recovering = false
	if row.row.ended < 0 {
		p.finish_feed(code)
	} else {
		p.finish_feed(row.row.code)
	}
	r.feed = none
	r.id = 0
}

// Return the event kind. A malformed response cannot advance a cursor
// or declare a program dead. The host can detach and reattach after an
// invalid packet. A revoked grant ends this subscription permanently.
pub fn (replay KeptReplay) accept(frame []u8) !string {
	mut r := replay.state
	if r.closed || r.busy || r.id == 0 { return error(store_refused) }
	r.busy = true
	defer { r.busy = false }
	if !r.store.current(r.permit) || r.closed || r.host.closed || r.program.state.closed != 0
		|| r.program.state.ended || (r.feed == none && r.program.state.feed != r.epoch) {
		r.closed = true
		r.drop_feed()
		return error(store_refused)
	}
	reply := kept_packet(frame, r.id)!
	b := reply.body
	if reply.kind == 3 && reply.payload.len == 0 {
		code := model.str_field(b, 'code')
		if code == '' { return error(kept_invalid) }
		if contracts.kept_missing(r.feed != none, code == 'ENOENT', code == 'ECONNRESET') {
			r.finish(none)!
			return 'missing'
		}
		r.retry()!
		return 'retry'
	}
	if f := r.feed {
		if reply.kind == 2 && reply.payload.len == 0 {
			code := int(kept_int(b, 'exitCode', -2147483648, 2147483647)!)
			if r.program.next_offset() < r.program.state.live_from { return error(kept_invalid) }
			r.finish(code)!
			return 'ended'
		}
		if reply.kind != 4 || model.str_field(b, 'kind') != 'output' { return error(kept_invalid) }
		offset := kept_int(b, 'offset', 0, 9007199254740991)!
		f.output(offset, reply.payload)!
		return 'output'
	}
	if reply.kind != 4 || model.str_field(b, 'kind') != 'attached' || reply.payload.len != 0 {
		return error(kept_invalid)
	}
	start := kept_int(b, 'from', 0, 9007199254740991)!
	end := kept_int(b, 'end', 0, 9007199254740991)!
	skipped := kept_int(b, 'skipped', 0, 9007199254740991)!
	cols := int(kept_int(b, 'cols', 1, 1000)!)
	rows := int(kept_int(b, 'rows', 1, 1000)!)
	if !contracts.kept_start(r.from, start, skipped, end) { return error(kept_invalid) }
	feed := r.program.connect(start, end, cols, rows)!
	if r.closed || r.host.closed {
		feed.detach() or {}
		return error(store_refused)
	}
	r.feed = feed
	r.delay = 0
	r.due = 0
	return 'attached'
}
