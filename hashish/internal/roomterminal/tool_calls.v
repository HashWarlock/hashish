module roomterminal

// Pi terminals/tools.ts, tools-object.ts and host.ts (MIT,
// docs/vroom/PI-LICENSE). Persist the stable target and offset before
// handing any bytes to a machine. No callback runs with an open write
// transaction except the trusted policy check.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.sqlite
import json2
import rand

pub struct TerminalCall {
pub:
	task     string
	kind     string // open, send, read, close
	terminal string
	number   int
	name     string
	machine  string
	folder   string
	wait     ?TerminalWait
	input    []u8 // prepared machine input, never a command for the local shell
}

pub struct TerminalEffect {
pub:
	token  string // opaque id for machine-side reconciliation
	kind   string
	window ToolWindow
	kept   string
	input  []u8
}

pub struct TerminalOutcome {
pub:
	token   string
	applied bool
	refused bool   // true only when certain the effect did not begin
	kept    string // non-secret machine identifier returned by open
}

pub struct TerminalSource {
pub:
	window     ToolWindow
	kept       string
	offset     i64
	mode       string = 'read'
	scrollback int
	wait       TerminalWait
}

pub struct TerminalSample {
pub:
	history            TerminalHistory
	foreground         string
	foreground_unknown bool
	waited             string
	screen             ?string
}

pub struct TerminalReply {
pub:
	terminal string
	number   int
	replay   bool
	output   string
	skipped  i64
	waited   string
	screen   bool
	text     string
}

// Only the trusted host binds the transport and receives the kept id.
// Neither input nor output is written to SQLite.
@[noinit]
pub struct TerminalTools {
	store  TerminalStore
	effect fn (TerminalEffect) !TerminalOutcome @[required]
	sample fn (TerminalSource) !TerminalSample  @[required]
}

pub fn (s TerminalStore) tools(effect fn (TerminalEffect) !TerminalOutcome,
	sample fn (TerminalSource) !TerminalSample) TerminalTools {
	return TerminalTools{s, effect, sample}
}

struct ToolReceipt {
	task      string
	signature string
	token     string
	kind      string
	start     i64
	window    StoredWindow
	done      bool
	replay    bool
	permit    WindowPermit
}

fn (c TerminalCall) signature(principal string) !string {
	if c.input.len > 1048576 { return error(store_refused) }
	if wait := c.wait {
		if c.kind == 'close' || wait.until !in ['', 'quiet', 'match', 'exit']
			|| wait.timeout_ms < 0 || wait.timeout_ms > 120000 || (wait.until == 'match') != (wait.pattern != '') {
			return error(store_refused)
		}
	}
	if c.kind !in ['read', 'send', 'open', 'close'] || c.task == '' || !safe_label(c.task, 200)
		|| c.number < 0 || !safe_label(c.name, 60) || c.input.len > 1048576
		|| (c.kind == 'send' && c.input.len == 0)
		|| (c.kind in ['read', 'close'] && c.input.len != 0) {
		return error(store_refused)
	}
	if c.kind == 'open' {
		if c.terminal != '' || c.number != 0 || !valid_location(c.machine, c.folder) {
			return error(store_refused)
		}
	} else if c.machine != '' || c.folder != ''
		|| int(c.terminal != '') + int(c.number != 0) + int(c.name != '') != 1
		|| (c.terminal != '' && !valid_terminal_id(c.terminal)) {
		return error(store_refused)
	}
	// Encode a fixed-order array to avoid delimiter collisions.
	return model.sha(json2.encode([principal, c.kind, c.terminal, c.number.str(), c.name, c.machine,
		c.folder, model.sha(c.input.bytestr()), json2.encode(c.preference())]))
}

fn (c TerminalCall) preference() TerminalWait {
	if wait := c.wait { return wait }
	return match c.kind {
		'open' { TerminalWait{ until: 'quiet', timeout_ms: 10000 } }
		'send' { TerminalWait{ until: 'quiet', timeout_ms: 5000 } }
		else { TerminalWait{} }
	}
}

fn (c TerminalCall) target(db &sqlite.Connection, room string) !StoredWindow {
	if c.terminal != '' { return window_find(db, room, c.terminal)! }
	sql := if c.number > 0 { 'number=?' } else { 'name=? ORDER BY opened LIMIT 1' }
	value := if c.number > 0 { c.number.str() } else { c.name }
	rows := window_rows(db, 'SELECT ' + window_fields + ' FROM windows WHERE room=? AND pending=0 AND ' + sql,
		[room, value], 1)!
	if rows.len != 1 { return error(store_refused) }
	return stored_window(rows[0])!
}

const call_query = 'SELECT signature,operation,id,number,machine,start,folder,nonce,done FROM calls WHERE room=? AND task=?'

fn (s TerminalStore) reserve(c TerminalCall) !ToolReceipt {
	signature := c.signature(s.scope.principal)!
	base := s.ticket('resolve', ToolWindow{})!
	room := s.scope.room
	task := model.sha(c.task)
	mut db := s.database(false, true)!
	defer { db.close() }
	found := window_rows(db, call_query, [room, task], 1)!
	if found.len == 1 {
		m := found[0]
		if m[8] !in ['0', '1'] || !valid_terminal_id(m[2]) || !valid_location(m[4], m[6])
			|| !valid_terminal_id(m[7]) {
			return error(store_refused)
		}
		n := int(window_number(m[3], 1, 2147483647)!)
		saved := window_number(m[5], 0, 9007199254740991)!
		// A confirmed close has no row. Never look up a reused number.
		win := if c.kind == 'close' && m[8] == '1' {
			StoredWindow{ row: ToolWindow{ terminal: m[2], number: n, machine: m[4], folder: m[6] } }
		} else {
			window_find(db, room, m[2])!
		}
		if win.row.number != n || win.row.machine != m[4] || win.row.folder != m[6] {
			return error(store_refused)
		}
		p := s.ticket(c.kind, win.row)!
		state := contracts.window_call(true, signature == m[0] && m[1] == c.kind,
			m[8] == '1', c.kind != 'read', s.current(base))
		if state == 3 { return error(store_uncertain) }
		if state != 2 || win.pending { return error(store_refused) }
		start := contracts.window_start(true, saved, win.cursor)
		if start < 0 { return error(store_refused) }
		s.finish(db, p)!
		return ToolReceipt{task, signature, m[7], c.kind, start, win, true, true, p}
	}
	// Pi sweeps older keys on a new start, never on an exact retry.
	// An ambiguous effect retains its reservation until reconciled.
	window_remove(db, 'DELETE FROM calls WHERE room=? AND created<? AND done=1',
		[room, contracts.window_expiry(base.started).str()])!
	win := if c.kind == 'open' {
		s.insert(db, rand.uuid_v4(), c.machine, c.folder, c.name, true, true)!
	} else {
		c.target(db, room)!
	}
	if (win.pending && c.kind != 'open') || (c.kind == 'send' && win.row.ended >= 0) {
		return error(store_refused)
	}
	if c.kind in ['send', 'close'] && window_rows(db,
		'SELECT 1 FROM calls WHERE room=? AND id=? AND done=0 LIMIT 1', [room, win.row.terminal], 1)!.len != 0 {
		return error(store_uncertain)
	}
	p := s.ticket(c.kind, win.row)!
	if contracts.window_call(false, false, false, c.kind != 'read', s.current(base)) != 1 {
		return error(store_refused)
	}
	start := contracts.window_start(false, 0, win.cursor)
	if start < 0 { return error(store_refused) }
	token := rand.uuid_v4()
	done := c.kind == 'read'
	window_write(db, 'INSERT INTO calls(room,task,signature,operation,id,number,machine,start,folder,nonce,created,done)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?)', [room, task, signature, c.kind, win.row.terminal,
		win.row.number.str(), win.row.machine, start.str(), win.row.folder, token, p.started.str(),
		int(done).str()])!
	s.finish(db, p)!
	return ToolReceipt{task, signature, token, c.kind, start, win, done, false, p}
}

// Commit a machine fact even if the requesting worker has since lost its
// grant. Returning an answer requires a separate live authorization check.
fn (s TerminalStore) settle(r ToolReceipt, result TerminalOutcome) !bool {
	room := s.scope.room
	id := r.window.row.terminal
	outcome := contracts.window_outcome(result.applied, result.refused, result.token == r.token)
	if outcome == 0 { return error(store_uncertain) }
	mut db := s.database(false, true)!
	defer { db.close() }
	fence := [room, r.task, r.signature, r.token, id]
	if outcome == 1 {
		window_write(db, 'DELETE FROM calls WHERE room=? AND task=? AND signature=? AND nonce=? AND id=? AND done=0', fence)!
		if r.kind == 'open' {
			window_write(db, 'DELETE FROM windows WHERE room=? AND id=? AND pending=1', [
				room,
				id,
			])!
		}
	} else {
		window_write(db, 'UPDATE calls SET done=1 WHERE room=? AND task=? AND signature=? AND nonce=? AND id=? AND done=0', fence)!
		match r.kind {
			'open' {
				if result.kept == '' || !safe_label(result.kept, 256) {
					return error(store_uncertain)
				}
				window_write(db, 'UPDATE windows SET pending=0,kept=? WHERE room=? AND id=? AND pending=1',
					[result.kept, room, id])!
			}
			'close' {
				window_write(db, 'DELETE FROM windows WHERE room=? AND id=? AND pending=0', [
					room,
					id,
				])!
			}
			'send' { window_find(db, room, id)! }
			else { return error(store_refused) }
		}
	}
	db.commit() or { return error(store_uncertain) }
	return outcome == 2
}

// Owner-only confirmation of an interrupted machine operation. No input
// is loaded or dispatched. A late token cannot finish a newer attempt.
pub fn (s TerminalStore) reconcile(task string, result TerminalOutcome) ! {
	if !safe_label(task, 200) || !valid_terminal_id(result.token) { return error(store_refused) }
	s.ticket('recover', ToolWindow{})!
	key := model.sha(task)
	room := s.scope.room
	mut db := s.database(false, false)!
	defer { db.close() }
	rows := window_rows(db, call_query, [room, key], 1)!
	if rows.len != 1 || rows[0][8] != '0' || rows[0][7] != result.token {
		return error(store_refused)
	}
	m := rows[0]
	win := window_find(db, room, m[2])!
	p := s.ticket('reconcile', win.row)!
	s.finish(db, p)!
	s.settle(ToolReceipt{key, m[0], m[7], m[1], 0, win, false, false, p}, result)!
}

fn (s TerminalStore) deliver(r ToolReceipt, next i64) !ToolWindow {
	room := s.scope.room
	mut db := s.database(false, true)!
	defer { db.close() }
	rows := window_rows(db, call_query, [room, r.task], 1)!
	if rows.len != 1 || rows[0][7] != r.token || rows[0][8] != '1' { return error(store_refused) }
	win := window_find(db, room, r.window.row.terminal)!
	if win.pending || win.row.machine != r.window.row.machine || win.row.folder != r.window.row.folder {
		return error(store_refused)
	}
	cursor := contracts.window_cursor(win.cursor, next)
	if cursor < 0 { return error(store_refused) }
	if cursor > win.cursor {
		window_write(db, 'UPDATE windows SET cursor=? WHERE room=? AND id=?',
			[cursor.str(), room, win.row.terminal])!
	}
	s.finish(db, r.permit)!
	return win.row
}

pub fn (h TerminalTools) execute(call TerminalCall) !TerminalReply {
	if call.input.len > 1048576 { return error(store_refused) }
	c := TerminalCall{ ...call, input: call.input.clone() }
	s := h.store
	r := s.reserve(c)!
	w := r.window
	mut kept := w.kept
	if !r.done {
		if !s.current(r.permit) {
			s.settle(r, TerminalOutcome{ token: r.token, refused: true })!
			return error(store_refused)
		}
		answer := h.effect(TerminalEffect{r.token, r.kind, w.row, kept, c.input}) or {
			return error(store_uncertain)
		}
		if !s.settle(r, answer)! { return error(store_refused) }
		if c.kind == 'open' { kept = answer.kept }
	}
	if !s.current(r.permit) { return error(store_refused) }
	if c.kind == 'close' {
		return TerminalReply{
			terminal: w.row.terminal
			number:   w.row.number
			replay:   r.replay
			text:     'Closed window ${w.row.number}.'
		}
	}
	sample := h.sample(TerminalSource{ window: w.row, kept: kept, offset: r.start, wait: c.preference() }) or { return error(store_refused) }
	if !s.current(r.permit) { return error(store_refused) }
	output, skipped := terminal_output(sample, r.start)!
	row := s.deliver(r, sample.history.next)!
	if !s.current(r.permit) { return error(store_refused) }
	return terminal_answer(row, r.replay, sample, output, skipped)
}

// Probe the foreground or a screen without advancing the agents' cursor.
// Metadata is checked again after the host returns. A removed window
// never resolves to the replacement bearing its old number.
fn (h TerminalTools) observe(row ToolWindow, action string, lines int) !(TerminalSample, WindowPermit) {
	s := h.store
	p := s.ticket(action, row)!
	mut db := s.database(false, false)!
	found := window_find(db, s.scope.room, row.terminal) or {
		db.close()
		return error(store_refused)
	}
	db.close()
	if found.pending || found.row != row || !s.current(p) { return error(store_refused) }
	sample := h.sample(TerminalSource{
		window:     row
		kept:       found.kept
		offset:     found.cursor
		mode:       action
		scrollback: lines
	}) or { return error(store_refused) }
	if !safe_label(sample.foreground, 512) { return error(store_refused) }
	mut after := s.database(false, false)!
	defer { after.close() }
	newer := window_find(after, s.scope.room, row.terminal)!
	if newer.pending || newer.row != row || newer.kept != found.kept { return error(store_refused) }
	s.finish(after, p)!
	return sample, p
}

pub fn (h TerminalTools) capture(id string, lines int) !TerminalReply {
	if !valid_terminal_id(id) || lines < 0 || lines > 100000 { return error(store_refused) }
	s := h.store
	s.ticket('resolve', ToolWindow{})!
	mut db := s.database(false, false)!
	found := window_find(db, s.scope.room, id) or {
		db.close()
		return error(store_refused)
	}
	db.close()
	if found.pending { return error(store_refused) }
	w := found.row
	sample, p := h.observe(w, 'capture', lines)!
	screen := sample.screen or { return error(store_refused) }
	text := w.capture_text(sample.foreground, sample.foreground_unknown, screen)!
	if !s.current(p) { return error(store_refused) }
	return TerminalReply{ terminal: w.terminal, number: w.number, screen: true, output: text.all_after('\n'), text: text }
}

pub fn (h TerminalTools) listing() !string {
	s := h.store
	p := s.ticket('list', ToolWindow{})!
	rows := s.list_windows()!
	mut grants := []WindowPermit{}
	mut lines := []string{}
	for row in rows {
		reading, permit := h.observe(row, 'inspect', 0)!
		lines << row.description(reading.foreground, reading.foreground_unknown)!
		grants << permit
	}
	for permit in grants {
		if !s.current(permit) { return error(store_refused) }
	}
	if !s.current(p) { return error(store_refused) }
	return terminal_list(lines)
}
