module roomterminal

// Pi terminals/store.ts and host.ts (MIT, docs/vroom/PI-LICENSE).
// The server owns this handle. A product has one private database.
// Every lookup, including a retry, is scoped to its authenticated room.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.security
import hashish.internal.sqlite
import hashish.internal.storage
import json2
import os

const store_refused = 'Terminal operation unavailable'
const store_uncertain = 'Terminal operation needs reconciliation'
const terminal_schema = '
CREATE TABLE owner(product TEXT PRIMARY KEY) WITHOUT ROWID;
CREATE TABLE windows(
 room TEXT NOT NULL, id TEXT NOT NULL, number INTEGER NOT NULL, name TEXT NOT NULL,
 machine TEXT NOT NULL, folder TEXT NOT NULL, opened INTEGER NOT NULL,
 agent INTEGER NOT NULL, kept TEXT NOT NULL, cursor INTEGER NOT NULL,
 ended INTEGER NOT NULL, code TEXT NOT NULL, pending INTEGER NOT NULL,
 PRIMARY KEY(room,id), UNIQUE(room,number)) WITHOUT ROWID;
CREATE UNIQUE INDEX by_opened ON windows(room,opened);
CREATE INDEX by_name ON windows(room,name,opened);
CREATE TABLE calls(
 room TEXT NOT NULL, task TEXT NOT NULL, signature TEXT NOT NULL, operation TEXT NOT NULL,
 id TEXT NOT NULL, number INTEGER NOT NULL, machine TEXT NOT NULL, start INTEGER NOT NULL,
 folder TEXT NOT NULL, nonce TEXT NOT NULL,
 created INTEGER NOT NULL, done INTEGER NOT NULL, PRIMARY KEY(room,task)) WITHOUT ROWID;
CREATE INDEX by_time ON calls(room,created);
CREATE INDEX by_terminal ON calls(room,id,done);
PRAGMA application_id=1213418840;
PRAGMA user_version=1;'

pub struct TerminalScope {
pub:
	root      string
	product   string
	room      string
	principal string
}

pub struct TerminalCheck {
pub:
	product   string
	room      string
	principal string
	action    string
	terminal  string
	machine   string
	folder    string
}

pub struct TerminalApproval {
pub:
	own_worker bool
	live       bool
	permit     bool
	work       bool
	located    bool
	epoch      i64
	expires_ms i64
}

@[noinit]
pub struct TerminalStore {
	scope TerminalScope
	path  string
	allow fn (TerminalCheck) TerminalApproval @[required]
	clock fn () i64 @[required]
}

struct WindowPermit {
	check   TerminalCheck
	epoch   i64
	expiry  i64
	started i64
}

// A page or agent never needs the kept-machine handle or read cursor.
pub struct ToolWindow {
pub:
	terminal string
	number   int
	name     string
	machine  string
	folder   string
	opened   i64
	agent    bool
	ended    i64 = -1
	code     ?int
}

struct StoredWindow {
	row     ToolWindow
	kept    string
	cursor  i64
	pending bool
}

pub fn terminal_store(scope TerminalScope, allow fn (TerminalCheck) TerminalApproval) !TerminalStore {
	return store_with_clock(scope, allow, action_wall)!
}

fn store_with_clock(scope TerminalScope, allow fn (TerminalCheck) TerminalApproval, clock fn () i64) !TerminalStore {
	if !roomfs.valid_product(scope.product) || !roomfs.valid_room(scope.room)
		|| !model.valid_principal(scope.principal) || scope.root == '' || scope.root.contains_u8(0) {
		return error(store_refused)
	}
	root := os.abs_path(scope.root)
	if !os.is_dir(root) || os.is_link(root) { return error(store_refused) }
	$if !windows {
		if os.lstat(root)!.mode & 0o077 != 0 { return error(store_refused) }
	}
	path := '.hashstack/terminals-' + model.sha(scope.product)[7..] + '.sqlite'
	s := TerminalStore{TerminalScope{ ...scope, root: root }, path, allow, clock}
	p := s.ticket('connect', ToolWindow{})!
	mut db := s.database(true, true)!
	defer { db.close() }
	s.finish(db, p)!
	return s
}

fn (s TerminalStore) ticket(action string, row ToolWindow) !WindowPermit {
	c := TerminalCheck{s.scope.product, s.scope.room, s.scope.principal, action, row.terminal, row.machine, row.folder}
	g := s.allow(c)
	now := s.clock()
	if !contracts.window_authorized(g.own_worker, g.live, g.permit, c.machine != '', g.work,
		action == 'open', g.located, now, g.expires_ms, g.epoch) {
		return error(store_refused)
	}
	return WindowPermit{c, g.epoch, g.expires_ms, now}
}

fn (s TerminalStore) current(t WindowPermit) bool {
	c := t.check
	g := s.allow(c)
	now := s.clock()
	ok := contracts.window_authorized(g.own_worker, g.live, g.permit, c.machine != '', g.work,
		c.action == 'open', g.located, now, g.expires_ms, g.epoch)
	return contracts.window_release(ok, t.epoch, g.epoch, now, t.started, t.expiry)
}

fn (s TerminalStore) finish(db &sqlite.Connection, p WindowPermit) ! {
	if !s.current(p) { return error(store_refused) }
	db.commit() or { return error(store_refused) }
}

fn window_rows(db &sqlite.Connection, text string, args []string, limit int) ![][]string {
	return db.query_limited(text, args, limit, 8388608) or { return error(store_refused) }
}

fn window_write(db &sqlite.Connection, text string, args []string) ! {
	stmt := db.prepare(text) or { return error(store_refused) }
	defer { stmt.close() }
	stmt.insert_one(args, store_refused) or { return error(store_refused) }
}

fn window_remove(db &sqlite.Connection, text string, args []string) ! {
	stmt := db.prepare(text) or { return error(store_refused) }
	defer { stmt.close() }
	stmt.delete_rows(args) or { return error(store_refused) }
}

fn (s TerminalStore) database(create bool, write bool) !&sqlite.Connection {
	mut db := if create {
		storage.private_sqlite_writer(s.scope.root, s.path) or { return error(store_refused) }
	} else if write {
		path := storage.private_sqlite_path(s.scope.root, s.path) or { return error(store_refused) }
		storage.connect_sqlite(path, storage.sqlite_read_write) or { return error(store_refused) }
	} else {
		storage.private_sqlite_reader(s.scope.root, s.path) or { return error(store_refused) }
	}
	mut valid := false
	defer { if !valid { db.close() } }
	db.limit_length(1048576)!
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA secure_delete=ON;')!
	db.exec(if write { 'BEGIN IMMEDIATE' } else { 'BEGIN' })!
	tag := window_rows(db, 'PRAGMA application_id', [], 1)!
	version := window_rows(db, 'PRAGMA user_version', [], 1)!
	if create && tag == [['0']] && version == [['0']] {
		if window_rows(db, 'SELECT 1 FROM sqlite_master LIMIT 1', [], 1)!.len != 0 {
			return error(store_refused)
		}
		db.exec(terminal_schema)!
		window_write(db, 'INSERT INTO owner VALUES(?)', [s.scope.product])!
	} else if tag != [['1213418840']] || version != [['1']]
		|| window_rows(db, 'SELECT product FROM owner', [], 1)! != [[s.scope.product]] {
		return error(store_refused)
	}
	valid = true
	return db
}

fn safe_label(value string, max int) bool {
	return value.len <= max * 4 && utf8.validate_str(value) && value.len_utf8() <= max
		&& !value.bytes().any(it < 32 || it == 127)
		&& security.outcome_matches('noCredentials', json2.Any(json2.null), value)
}

fn valid_location(machine string, folder string) bool {
	if machine == '' || !safe_label(machine, 256) || !safe_label(folder, 4096) { return false }
	return folder.starts_with('/') || folder.starts_with(r'\\')
		|| (folder.len >= 3 && folder[0].is_letter() && folder[1] == `:` && folder[2] in [
			`/`,
			`\\`,
		])
}

fn window_number(value string, min i64, max i64) !i64 {
	number := value.i64()
	if number.str() != value || number < min || number > max { return error(store_refused) }
	return number
}

const window_fields = 'id,number,name,machine,folder,opened,agent,kept,cursor,ended,code,pending'

fn stored_window(r []string) !StoredWindow {
	if r.len != 12 || !valid_terminal_id(r[0]) || !safe_label(r[2], 60) || !valid_location(r[3], r[4])
		|| !safe_label(r[7], 256) || r[6] !in ['0', '1'] || r[11] !in ['0', '1'] {
		return error(store_refused)
	}
	number := int(window_number(r[1], 1, 2147483647)!)
	opened := window_number(r[5], 0, 9007199254740991)!
	cursor := window_number(r[8], 0, 9007199254740991)!
	ended := window_number(r[9], -1, 9007199254740991)!
	mut code := ?int(none)
	if r[10] != '' {
		if ended < 0 { return error(store_refused) }
		code = int(window_number(r[10], -2147483648, 2147483647)!)
	}
	return StoredWindow{ToolWindow{r[0], number, r[2], r[3], r[4], opened, r[6] == '1', ended, code}, r[7], cursor, r[11] == '1'}
}

fn window_find(db &sqlite.Connection, room string, id string) !StoredWindow {
	rows := window_rows(db, 'SELECT ' + window_fields + ' FROM windows WHERE room=? AND id=?', [
		room,
		id,
	], 1)!
	if rows.len != 1 { return error(store_refused) }
	return stored_window(rows[0])!
}

const window_order = ' FROM windows WHERE room=? ORDER BY opened'

pub fn (s TerminalStore) list_windows() ![]ToolWindow {
	permit := s.ticket('list', ToolWindow{})!
	mut db := s.database(false, false)!
	defer { db.close() }
	rows := window_rows(db, 'SELECT ' + window_fields + window_order, [s.scope.room], 32768)!
	mut result := []ToolWindow{}
	mut grants := []WindowPermit{}
	for raw in rows {
		found := stored_window(raw)!
		if found.pending { continue }
		access := s.ticket('inspect', found.row) or { continue }
		grants << access
		result << found.row
	}
	for access in grants {
		if !s.current(access) { return error(store_refused) }
	}
	s.finish(db, permit)!
	return result
}

fn (s TerminalStore) insert(db &sqlite.Connection, id string, machine string, folder string, name string,
	agent bool, pending bool) !StoredWindow {
	room := s.scope.room
	if !valid_terminal_id(id) || !valid_location(machine, folder) || !safe_label(name, 60) {
		return error(store_refused)
	}
	rows := window_rows(db, 'SELECT number,opened,agent,ended' + window_order, [room], 32768)!
	mut taken := map[int]bool{}
	mut running := 0
	mut latest := i64(-1)
	for r in rows {
		taken[int(window_number(r[0], 1, 2147483647)!)] = true
		latest = window_number(r[1], 0, 9007199254740991)!
		if r[2] == '1' && r[3] == '-1' { running++ }
	}
	opened := contracts.window_opened(s.clock(), latest)
	if opened < 0 || !contracts.window_capacity(running, agent) || rows.len >= 32768 {
		return error(store_refused)
	}
	mut number := 1
	for (number in taken) { number++ }
	window_write(db, 'INSERT INTO windows(room,' + window_fields + ') VALUES(?,?,?,?,?,?,?,?,?,0,-1,?,?)',
		[room, id, number.str(), name, machine, folder, opened.str(), int(agent).str(), '', '',
			int(pending).str()])!
	return window_find(db, room, id)!
}

// Called by the trusted lifecycle owner only. The first exit wins.
pub fn (s TerminalStore) record_end(id string, code ?int) ! {
	s.ticket('resolve', ToolWindow{})!
	mut db := s.database(false, true)!
	defer { db.close() }
	found := window_find(db, s.scope.room, id)!
	p := s.ticket('end', found.row)!
	if found.pending { return error(store_refused) }
	if found.row.ended < 0 {
		value := if n := code { n.str() } else { '' }
		window_write(db, 'UPDATE windows SET ended=?,code=? WHERE room=? AND id=? AND ended=-1',
			[p.started.str(), value, s.scope.room, id])!
	}
	s.finish(db, p)!
}

pub fn (s TerminalStore) rename_window(id string, name string) ! {
	s.ticket('resolve', ToolWindow{})!
	if !safe_label(name, 60) { return error(store_refused) }
	mut db := s.database(false, true)!
	defer { db.close() }
	found := window_find(db, s.scope.room, id)!
	if found.pending { return error(store_refused) }
	p := s.ticket('rename', found.row)!
	window_write(db, 'UPDATE windows SET name=? WHERE room=? AND id=?', [name, s.scope.room, id])!
	s.finish(db, p)!
}

// Only after the machine owner has retired the session's programs.
pub fn (s TerminalStore) clear_session() ! {
	p := s.ticket('clear', ToolWindow{})!
	mut db := s.database(false, true)!
	defer { db.close() }
	window_remove(db, 'DELETE FROM calls WHERE room=?', [s.scope.room])!
	window_remove(db, 'DELETE FROM windows WHERE room=?', [s.scope.room])!
	s.finish(db, p)!
}

// A trusted owner can register an existing person-opened terminal.
// Its machine handle is never returned by the list API.
pub fn (s TerminalStore) register_window(id string, machine string, folder string, name string,
	kept string) !ToolWindow {
	if kept == '' || !safe_label(kept, 256) || !valid_terminal_id(id) || !valid_location(machine, folder) {
		return error(store_refused)
	}
	p := s.ticket('register', ToolWindow{ terminal: id, machine: machine, folder: folder })!
	mut db := s.database(false, true)!
	defer { db.close() }
	// Reject reuse while receipts can still point to the old terminal.
	if window_rows(db, 'SELECT 1 FROM calls WHERE room=? AND id=? LIMIT 1', [
		s.scope.room,
		id,
	], 1)!.len != 0 {
		return error(store_refused)
	}
	win := s.insert(db, id, machine, folder, name, false, false)!
	window_write(db, 'UPDATE windows SET kept=? WHERE room=? AND id=?', [kept, s.scope.room, id])!
	s.finish(db, p)!
	return win.row
}

// Recovery is an owner capability, separate from listing or sampling.
pub fn (s TerminalStore) restore_window(id string) !TerminalSource {
	s.ticket('recover', ToolWindow{})!
	mut db := s.database(false, false)!
	defer { db.close() }
	win := window_find(db, s.scope.room, id)!
	if win.pending || win.kept == '' { return error(store_refused) }
	s.finish(db, s.ticket('restore', win.row)!)!
	return TerminalSource{ window: win.row, kept: win.kept, offset: win.cursor, mode: 'restore' }
}

// Recover a machine token after a host restart without recovering any
// command input. Reconciliation requires independent machine evidence.
pub fn (s TerminalStore) interrupted(task string) !TerminalEffect {
	if task == '' || !safe_label(task, 200) { return error(store_refused) }
	s.ticket('recover', ToolWindow{})!
	mut db := s.database(false, false)!
	defer { db.close() }
	rows := window_rows(db, call_query, [s.scope.room, model.sha(task)], 1)!
	if rows.len != 1 || rows[0][8] != '0' || rows[0][1] !in ['open', 'send', 'close']
		|| !valid_terminal_id(rows[0][7]) {
		return error(store_refused)
	}
	win := window_find(db, s.scope.room, rows[0][2])!
	s.finish(db, s.ticket('inspect_pending', win.row)!)!
	return TerminalEffect{ token: rows[0][7], kind: rows[0][1], window: win.row, kept: win.kept }
}
