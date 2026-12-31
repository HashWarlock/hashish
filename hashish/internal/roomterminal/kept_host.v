module roomterminal

// Pi MachineTerminals and KeptRows (MIT, docs/vroom/PI-LICENSE).
// One serialized owner loop for a product, a workspace and one machine.
// Host capabilities and unprojected rows never go to the page or worker.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import json2

pub struct KeptCheck {
pub:
	product   string
	workspace string
	machine   string
	principal string
	closing   bool
}

pub struct KeptGrant {
pub:
	person     bool
	live       bool
	use        bool
	edit       bool
	epoch      i64
	expires_ms i64
}

pub struct KeptHostConfig {
pub:
	product   string
	workspace string
	machine   string
	home      string
	// A dedicated, synchronized pi-env channel to this machine. Exchange
	// receives one complete request and returns the corresponding reply.
	exchange  fn ([]u8) ![]u8          @[required]
	authorize fn (KeptCheck) KeptGrant @[required]
	// Look up liveness as the server. Resolve visible names separately
	// for each reader. An empty name never offers a navigation target.
	live fn (string) !bool           @[required]
	name fn (string, string) !string @[required]
}

@[noinit]
pub struct KeptHost {
	state &MachineIndex
}

struct KeptBinding {
	entry KeptEntry
	row   KeptProgram
	store int = -1
}

struct MachineIndex {
	config KeptHostConfig
	stores []TerminalStore
	scope  string
	clock  fn () i64 @[required]
mut:
	closed   bool
	busy     bool
	serving  bool
	request  i64
	attached int
	due      i64
	last     i64
	failures i64
	failure  string
	rows     []KeptBinding
}

pub fn kept_host(config KeptHostConfig, stores []TerminalStore) !KeptHost {
	return kept_host_with_clock(config, stores, action_wall)!
}

fn kept_host_with_clock(config KeptHostConfig, stores []TerminalStore, clock fn () i64) !KeptHost {
	if !roomfs.valid_product(config.product) || !roomfs.valid_room(config.workspace)
		|| config.machine == '' || !safe_label(config.machine, 256)
		|| (config.home != '' && !placed_folder(config.home)) || stores.len > 4096 {
		return error(store_refused)
	}
	mut seen := map[string]bool{}
	for s in stores {
		if s.scope.product != config.product || s.scope.room in seen || s.scope.root != stores[0].scope.root {
			return error(store_refused)
		}
		seen[s.scope.room] = true
	}
	mut m := &MachineIndex{
		config: config
		stores: stores.clone()
		scope:  'pi.terminals.kept:' + config.workspace
		clock:  clock
	}
	hello := m.send({
		'op':       json2.Any('hello')
		'protocol': json2.Any(1)
	})!
	if hello.kind != 2 || kept_int(hello.body, 'protocol', 1, 1)! != 1 {
		return error(kept_unsupported)
	}
	features := model.field(hello.body, 'features')
	if features !is []json2.Any || !features.as_array().any(it is string && it.str() == 'keptPty') {
		return error(kept_unsupported)
	}
	return KeptHost{m}
}

pub fn (h KeptHost) stop() {
	mut m := h.state
	m.closed = true
	m.rows = []
}

fn (mut m MachineIndex) send(body map[string]json2.Any) !KeptPacket {
	if m.closed || m.request >= 4294967295 { return error(kept_unreachable) }
	m.request++
	id := m.request
	request := kept_encode(1, id, body, [])!
	raw := m.config.exchange(request) or { return error(kept_unreachable) }
	if m.closed { return error(kept_unreachable) }
	packet := kept_packet(raw, id)!
	if packet.kind !in [2, 3] || packet.payload.len > 0 { return error(kept_invalid) }
	return packet
}

fn (mut m MachineIndex) listed() ![]KeptEntry {
	packet := m.send({
		'op':    json2.Any('ptyList')
		'scope': json2.Any(m.scope)
	})!
	if packet.kind == 3 {
		if model.str_field(packet.body, 'code') == 'ENOTSUP' { return error(kept_unsupported) }
		message := model.str_field(packet.body, 'message')
		if message != '' && safe_label(message, 512) { return error(message) }
		return error(kept_unreachable)
	}
	return kept_entries(packet.body)!
}

// Only explicitly enrolled stores participate. Reject ambiguous machine
// handles even when both rows would have the same display label.
struct MachineHeld {
	store  int
	window StoredWindow
}

fn (m &MachineIndex) held() !map[string]MachineHeld {
	mut out := map[string]MachineHeld{}
	for index, s in m.stores {
		ticket := s.ticket('kept_index', ToolWindow{ machine: m.config.machine })!
		mut db := s.database(false, false)!
		rows := window_rows(db, 'SELECT ' + window_fields + ' FROM windows WHERE room=? AND machine=?',
			[s.scope.room, m.config.machine], 32768) or {
			db.close()
			return error(store_refused)
		}
		s.finish(db, ticket) or {
			db.close()
			return error(store_refused)
		}
		db.close()
		for raw in rows {
			w := stored_window(raw)!
			if w.row.terminal in out || out.len >= 32768 { return error(store_refused) }
			out[w.row.terminal] = MachineHeld{index, w}
		}
	}
	return out
}

fn (m &MachineIndex) row_id(entry KeptEntry) string {
	return model.sha(json2.encode([m.scope, m.config.product, m.config.machine, entry.id,
		entry.started.str(), entry.tag.terminal, entry.tag.session]))[7..]
}

fn (m &MachineIndex) bind_list(entries []KeptEntry) ![]KeptBinding {
	held := m.held()!
	mut handles := map[string]string{}
	for key, record in held {
		if record.window.kept == '' { continue }
		if record.window.kept in handles { return error(store_refused) }
		handles[record.window.kept] = key
	}
	mut rows := []KeptBinding{cap: entries.len}
	mut live := map[string]bool{}
	for e in entries {
		tag := e.tag
		r := held[tag.terminal] or { MachineHeld{ store: -1 } }
		matched := r.store >= 0 && r.window.kept == e.id
		conflict := (e.id in handles && handles[e.id] != tag.terminal)
			|| (matched && m.stores[r.store].scope.room != tag.session)
		kind := contracts.kept_match(e.id in handles, matched, r.window.pending, conflict)
		if kind < 0 { return error(store_uncertain) }
		id := m.row_id(e)
		if kind == 0 {
			rows << KeptBinding{
				entry: e
				row:   KeptProgram{ id: id, number: tag.number, name: tag.name, folder: tag.folder, started: e.started, exit_code: e.exit_code }
			}
			continue
		}
		room := m.stores[r.store].scope.room
		if room !in live { live[room] = m.config.live(room) or { return error(store_refused) } }
		w := r.window.row
		rows << KeptBinding{
			entry: e
			store: r.store
			row:   KeptProgram{
				id:        id
				number:    w.number
				name:      w.name
				folder:    w.folder
				session:   room
				archived:  !live[room]
				started:   e.started
				exit_code: e.exit_code
			}
		}
	}
	return rows
}

fn (mut m MachineIndex) tick() !i64 {
	now := m.clock()
	if now < m.last || contracts.kept_next(now) < 0 { return error(store_refused) }
	m.last = now
	return now
}

// A failed pass invalidates every client's delta base. A silent read
// during failure still returns the error. Only a successful pass heals it.
fn (mut m MachineIndex) refresh(force bool) ! {
	now := m.tick()!
	mode := contracts.kept_poll(!m.closed, m.busy, m.attached, now, m.due, force)
	if mode < 0 { return error(store_refused) }
	if mode == 0 {
		if m.failure != '' { return error(m.failure) }
		return
	}
	m.busy = true
	defer {
		m.busy = false
		completed := m.tick() or { i64(-1) }
		m.due = contracts.kept_next(completed)
		if m.closed || m.attached == 0 || m.due < 0 {
			m.rows = []
			m.due = 0
		}
	}
	next := m.read_machine() or {
		m.rows = []
		if m.failure == '' { m.failures++ }
		m.failure = err.msg()
		return error(m.failure)
	}
	m.failure = ''
	m.rows = next
}

fn (mut m MachineIndex) read_machine() ![]KeptBinding {
	entries := m.listed()!
	return m.bind_list(entries)!
}

// After a host restart an open without initial input can be reconciled
// by one exact, scoped, tagged program. Never infer a send or a failure
// from absence, or attach a program belonging to another room.
pub fn (h KeptHost) recover_open(room string, call TerminalCall) !string {
	mut m := h.state
	if m.closed || m.busy || m.serving || call.kind != 'open' || call.input.len != 0 || call.machine != m.config.machine {
		return error(store_refused)
	}
	m.busy = true
	defer { m.busy = false }
	for s in m.stores {
		if s.scope.room != room { continue }
		effect := s.interrupted(call.task)!
		win := effect.window
		permit := s.ticket('adopt', win)!
		if win.machine != m.config.machine || win.name != call.name || win.folder != call.folder {
			return error(store_refused)
		}
		signature := call.signature(s.scope.principal)!
		mut db := s.database(false, false)!
		defer { db.close() }
		rows := window_rows(db, call_query, [room, model.sha(call.task)], 1)!
		if rows.len != 1 || rows[0][0] != signature || rows[0][7] != effect.token || effect.kind != 'open' {
			return error(store_refused)
		}
		s.finish(db, permit)!
		list := m.listed()!
		candidates := list.filter(it.tag.terminal == win.terminal)
		if candidates.len != 1 { return error(store_uncertain) }
		found := candidates[0]
		tag := found.tag
		same := tag.session == room && tag.number == win.number && tag.name == win.name && tag.folder == win.folder
		held := m.held()!
		r := held[win.terminal] or { return error(store_refused) }
		for _, owner in held {
			if owner.window.kept == found.id { return error(store_uncertain) }
		}
		if !contracts.kept_adopt(r.window.pending, effect.kind == 'open', call.input.len == 0,
			candidates.len, same && r.window.row == win, !m.closed && s.current(permit)) {
			return error(store_uncertain)
		}
		s.reconcile(call.task, TerminalOutcome{ token: effect.token, applied: true, kept: found.id })!
		m.due = 0
		return win.terminal
	}
	return error(store_refused)
}
