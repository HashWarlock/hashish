module roomboard

// One private file per product, room and board. Neither a board body nor
// a browser request supplies any part of the storage key or identity.
import hashish.internal.contracts
import hashish.internal.model { encode, sha, str_field, valid_principal, valid_uuid }
import hashish.internal.roomfs
import hashish.internal.sqlite
import hashish.internal.storage
import json2
import os
import rand

pub struct Scope {
pub:
	product   string
	room      string
	board     string
	principal string
	kind      string
	session   string
}

pub struct Grant {
pub:
	generation i64
	read       bool
	draw       bool
	wipe       bool
	make       bool
	retire     bool
}

struct Handle {
mut:
	open    bool = true
	busy    bool
	history History
	feed    ?&Feed
}

@[noinit]
pub struct Board {
	root      string
	scope     Scope
	instance  string
	authorize fn (Scope) Grant @[required]
	state     &Handle
}

pub struct Receipt {
pub:
	revision i64
	ids      []string
	modified bool
}

const ddl = 'CREATE TABLE scope(product TEXT NOT NULL, room TEXT NOT NULL, board TEXT NOT NULL, instance TEXT PRIMARY KEY,
	revision INTEGER NOT NULL CHECK(revision BETWEEN 0 AND 9007199254740991),
	next_z INTEGER NOT NULL CHECK(next_z BETWEEN 0 AND 9007199254740991), retired INTEGER NOT NULL CHECK(retired IN (0,1)));
CREATE TABLE items(item TEXT PRIMARY KEY, z INTEGER NOT NULL CHECK(z>=0), author TEXT NOT NULL, data TEXT NOT NULL,
	points INTEGER NOT NULL CHECK(points BETWEEN 0 AND 2000), chars INTEGER NOT NULL CHECK(chars BETWEEN 0 AND 2000));
CREATE UNIQUE INDEX by_z ON items(z);
CREATE TABLE erased(item TEXT NOT NULL UNIQUE, z INTEGER NOT NULL CHECK(z>=0), author TEXT NOT NULL, data TEXT NOT NULL,
	points INTEGER NOT NULL CHECK(points BETWEEN 0 AND 2000), chars INTEGER NOT NULL CHECK(chars BETWEEN 0 AND 2000),
	sequence INTEGER PRIMARY KEY);
PRAGMA application_id=1213416002;
PRAGMA user_version=1;'
const columns = 'item,z,author,data,points,chars'
const by_z = 'SELECT ' + columns + ' FROM items ORDER BY z'
const above = 'SELECT ' + columns + ' FROM items WHERE z>? ORDER BY z'

fn (scope Scope) file() string {
	return '.hashstack/board-' + sha(scope.product + '/' + scope.room + '/' + scope.board)[7..] + '.sqlite'
}

fn (scope Scope) author() string {
	mut data := {
		'kind': json2.Any(scope.kind)
	}
	if scope.kind == 'person' { data['person'] = scope.principal }
	if scope.kind == 'agent' { data['session'] = scope.session }
	return encode(data)
}

fn valid_author(data map[string]json2.Any) bool {
	return match str_field(data, 'kind') {
		'person' { data.len == 2 && valid_principal(str_field(data, 'person')) }
		'agent' { data.len == 2 && roomfs.valid_room(str_field(data, 'session')) }
		'server' { data.len == 1 }
		else { false }
	}
}

fn (scope Scope) valid() bool {
	return roomfs.valid_product(scope.product) && roomfs.valid_room(scope.room) && valid_uuid(scope.board)
		&& valid_principal(scope.principal) && scope.kind in ['person', 'agent', 'server']
		&& if scope.kind == 'agent' {
			roomfs.valid_room(scope.session)
		} else {
			scope.session == ''
		}
}

fn can_use(s Scope, grant Grant, op int) bool {
	return contracts.board_access(op, grant.generation > 0, s.kind == 'person', s.kind == 'agent',
		s.kind == 'server', grant.read, grant.draw, grant.wipe, grant.make, grant.retire)
}

fn (b Board) check(op int) i64 {
	if !b.state.open { return 0 }
	grant := b.authorize(b.scope)
	if !b.state.open || !can_use(b.scope, grant, op) { return 0 }
	return grant.generation
}

fn (b Board) enter(op int) !i64 {
	mut state := b.state
	if !state.open || state.busy { return error(unavailable) }
	state.busy = true
	generation := b.check(op)
	if generation <= 0 {
		state.busy = false
		return error(unavailable)
	}
	return generation
}

fn (b Board) finish(op int, generation i64) ! {
	after := b.check(op)
	if !contracts.board_current(generation, after, after > 0, b.state.open) {
		return error(unavailable)
	}
}

fn (b Board) leave() {
	mut state := b.state
	state.busy = false
}

pub fn (b Board) close() {
	mut state := b.state
	state.open = false
	state.history = History{}
}

fn one(db &sqlite.Connection, statement string, args []string) ! {
	stmt := db.prepare(statement)!
	defer { stmt.close() }
	stmt.insert_one(args, unavailable)!
}

fn (b Board) connect(create bool, write bool) !&sqlite.Connection {
	file := b.scope.file()
	mut db := if create {
		storage.private_sqlite_writer(b.root, file)!
	} else if write {
		storage.connect_sqlite(storage.private_sqlite_path(b.root, file)!, storage.sqlite_read_write)!
	} else {
		storage.private_sqlite_reader(b.root, file)!
	}
	mut ok := false
	defer { if !ok { db.close() } }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=750;')!
	if write { db.exec('BEGIN IMMEDIATE')! } else { db.exec('BEGIN')! }
	app := db.query('PRAGMA application_id', [])!
	version := db.query('PRAGMA user_version', [])!
	if create && app == [['0']] && version == [['0']] && db.query('SELECT 1 FROM sqlite_master LIMIT 1', [])!.len == 0 {
		db.exec(ddl)!
		one(db, 'INSERT INTO scope VALUES(?,?,?,?,0,0,0)', [b.scope.product, b.scope.room,
			b.scope.board, rand.uuid_v4()])!
	} else if app != [['1213416002']] || version != [['1']] {
		return error(unavailable)
	}
	ok = true
	return db
}

struct Meta {
	instance string
	revision i64
	next_z   i64
	retired  bool
}

fn safe_counter(s string) !i64 {
	n := s.i64()
	if s != n.str() || n < 0 || n > 9007199254740991 { return error(unavailable) }
	return n
}

fn (b Board) meta(db &sqlite.Connection, allow_retired bool) !Meta {
	rows := db.query_limited('SELECT product,room,board,instance,revision,next_z,retired FROM scope LIMIT 2', [], 2, 2048)!
	if rows.len != 1 { return error(unavailable) }
	r := rows[0]
	if r[0] != b.scope.product || r[1] != b.scope.room || r[2] != b.scope.board || !valid_uuid(r[3])
		|| (b.instance != '' && r[3] != b.instance) || r[6] !in ['0', '1'] || (r[6] == '1' && !allow_retired) {
		return error(unavailable)
	}
	return Meta{r[3], safe_counter(r[4])!, safe_counter(r[5])!, r[6] == '1'}
}

// Create is an explicit authorized operation. Reopening never creates
// files, clears an incompatible schema or revives a retired identity.
pub fn open(root string, scope Scope, create bool, authorize fn (Scope) Grant) !Board {
	if root == '' || root.contains('\x00') || !scope.valid() { return error(unavailable) }
	base := os.abs_path(root)
	if os.is_link(base) || !os.is_dir(base) { return error(unavailable) }
	$if !windows {
		st := os.lstat(base) or { return error(unavailable) }
		if st.mode & 0o077 != 0 { return error(unavailable) }
	}
	start := Board{base, scope, '', authorize, &Handle{}}
	op := if create { 6 } else { 0 }
	generation := start.enter(op)!
	defer { start.leave() }
	mut db := start.connect(create, create) or { return error(unavailable) }
	defer { db.close() }
	meta := start.meta(db, false) or { return error(unavailable) }
	if create && start.check(0) != generation { return error(unavailable) }
	start.finish(op, generation)!
	db.commit() or { return error(unavailable) }
	return Board{ ...start, instance: meta.instance }
}

fn decode_row(r []string) !Row {
	if r.len != 6 || r[4].i64() !in 0 .. 2001 || r[5].i64() !in 0 .. 2001 {
		return error(unavailable)
	}
	return Row{r[0], safe_counter(r[1])!, r[2], r[3], r[4].int(), r[5].int()}
}

fn find_row(db &sqlite.Connection, id string, erased bool) !Row {
	statement := if erased {
		'SELECT ' + columns + ' FROM erased WHERE item=?'
	} else {
		'SELECT ' + columns + ' FROM items WHERE item=?'
	}
	rows := db.query_limited(statement, [id], 1, 524288)!
	if rows.len == 0 { return Row{} }
	return decode_row(rows[0])!
}

fn (row Row) save(db &sqlite.Connection, erased bool) ! {
	args := [row.id, row.z.str(), row.author, row.data, row.points.str(), row.chars.str()]
	if erased {
		one(db, 'INSERT OR REPLACE INTO erased(' + columns + ') VALUES(?,?,?,?,?,?)', args)!
	} else {
		one(db, 'INSERT INTO items VALUES(?,?,?,?,?,?)', args)!
	}
}

fn budgets(db &sqlite.Connection) ! {
	r := db.query('SELECT count(*),coalesce(sum(points),0),coalesce(sum(chars),0) FROM items', [])![0]
	match contracts.board_quota(safe_counter(r[0])!, safe_counter(r[1])!, safe_counter(r[2])!) {
		0 {}
		1 { return error('fullItems') }
		2 { return error('fullPoints') }
		3 { return error('fullText') }
		else { return error(unavailable) }
	}
}

fn prune(db &sqlite.Connection) ! {
	n := safe_counter(db.query('SELECT count(*) FROM erased', [])![0][0])!
	drop := contracts.board_discard(n)
	if drop == 0 { return }
	stmt := db.prepare('DELETE FROM erased WHERE sequence IN (SELECT sequence FROM erased ORDER BY sequence LIMIT ?)')!
	defer { stmt.close() }
	stmt.delete_rows([drop.str()])!
}
