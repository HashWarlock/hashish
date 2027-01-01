module roomreviews

// One private SQLite file per (product, home session, document). The host
// binds all three identifiers, the principal and the access callback before
// accepting any commands from the editor.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.security
import hashish.internal.sqlite
import hashish.internal.storage
import json2
import os

const refused = 'Document operation unavailable'
const conflict = 'Document changed. Refresh before editing.'
const schema = '
CREATE TABLE page (id TEXT PRIMARY KEY, name TEXT NOT NULL, body TEXT NOT NULL,
 digest TEXT NOT NULL, units INTEGER NOT NULL, rev INTEGER NOT NULL, floor INTEGER NOT NULL);
CREATE TABLE moves (rev INTEGER, step INTEGER, first_unit INTEGER NOT NULL,
 last_unit INTEGER NOT NULL, added INTEGER NOT NULL, units INTEGER NOT NULL, PRIMARY KEY(rev,step));
CREATE TABLE drafts (owner TEXT PRIMARY KEY, request TEXT NOT NULL UNIQUE, frozen TEXT NOT NULL);
CREATE TABLE notes (owner TEXT, position INTEGER, first_unit INTEGER NOT NULL,
 last_unit INTEGER NOT NULL, gone INTEGER NOT NULL, note TEXT NOT NULL, selected TEXT NOT NULL, PRIMARY KEY(owner,position));
CREATE TABLE receipts (owner TEXT, request TEXT, PRIMARY KEY(owner,request));
CREATE TABLE caret (id INTEGER PRIMARY KEY, actor TEXT NOT NULL, epoch INTEGER NOT NULL,
 expires INTEGER NOT NULL, at_unit INTEGER NOT NULL);
PRAGMA application_id=1213418837;
PRAGMA user_version=2;'

const editor_schema = '
CREATE TABLE editing (owner TEXT PRIMARY KEY);
PRAGMA user_version=3;'

pub struct Scope {
pub:
	root      string
	product   string
	session   string
	document  string
	kind      string
	principal string
}

pub struct Check {
pub:
	principal string
	kind      string
	product   string
	session   string
	document  string
	action    string
}

pub struct Grant {
pub:
	read       bool
	allow      bool
	home       bool
	epoch      i64
	expires_ms i64
}

@[noinit]
pub struct Editor {
	scope  Scope
	key    string
	path   string
	access fn (Check) Grant @[required]
}

struct Ticket {
	action string
	grant  Grant
}

struct Page {
	name  string
	body  string
	units int
	rev   int
	floor int
}

pub fn open(s Scope, access fn (Check) Grant) !Editor {
	if !roomfs.valid_product(s.product) || !roomfs.valid_room(s.session)
		|| !model.valid_uuid(s.document) || s.kind !in ['person', 'agent']
		|| !model.valid_digest(s.principal) || s.root == '' || s.root.contains_u8(0) {
		return error(refused)
	}
	root := os.abs_path(s.root)
	if !os.is_dir(root) || os.is_link(root) { return error(refused) }
	$if !windows {
		if os.lstat(root)!.mode & 0o077 != 0 { return error(refused) }
	}
	key := s.product + '/' + s.session + '/' + s.document
	w := Editor{Scope{ ...s, root: root }, key, '.hashstack/reviews-' + model.sha(key)[7..] + '.sqlite', access}
	w.permit('read')!
	return w
}

fn (w Editor) permit(action string) !Ticket {
	s := w.scope
	g := w.access(Check{s.principal, s.kind, s.product, s.session, s.document, action})
	if !allowed(s.kind, action, g) { return error(refused) }
	return Ticket{action, g}
}

fn (w Editor) current(t Ticket) bool {
	fresh := w.permit(t.action) or { return false }
	return contracts.review_release(allowed(w.scope.kind, t.action, t.grant), t.grant.epoch, fresh.grant.epoch)
}

fn (w Editor) finish(db &sqlite.Connection, t Ticket) ! {
	if !w.current(t) { return error(refused) }
	db.commit() or { return error(refused) }
}

fn safe(body string) bool {
	if body.len > 6291456 || !utf8.validate_str(body) || body.contains_u8(0)
		|| !security.outcome_matches('noCredentials', json2.Any(json2.null), body) {
		return false
	}
	if body.trim_space().starts_with('{') || body.trim_space().starts_with('[') {
		value := model.parse_json(body) or { return true }
		return security.outcome_matches('noCredentials', json2.Any(json2.null), value)
	}
	return true
}

fn change(db &sqlite.Connection, query string, args []string) ! {
	stmt := db.prepare(query) or { return error(refused) }
	defer { stmt.close() }
	stmt.insert_one(args, refused) or { return error(refused) }
}

fn remove(db &sqlite.Connection, query string, args []string) ! {
	stmt := db.prepare(query) or { return error(refused) }
	defer { stmt.close() }
	stmt.delete_rows(args) or { return error(refused) }
}

fn read_rows(db &sqlite.Connection, query string, args []string, limit int) ![][]string {
	return db.query_limited(query, args, limit, 8388608) or { return error(refused) }
}

fn number(value string) !int {
	n := value.int()
	if n < 0 || n.str() != value { return error(refused) }
	return n
}

fn (w Editor) begin(action string) !(&sqlite.Connection, Ticket) {
	t := w.permit(action)!
	read := action in ['read', 'select']
	mut db := if action == 'create' {
		storage.private_sqlite_writer(w.scope.root, w.path) or { return error(refused) }
	} else if read {
		storage.private_sqlite_reader(w.scope.root, w.path) or { return error(refused) }
	} else {
		path := storage.private_sqlite_path(w.scope.root, w.path) or { return error(refused) }
		storage.connect_sqlite(path, storage.sqlite_read_write) or { return error(refused) }
	}
	mut ok := false
	defer { if !ok { db.close() } }
	db.limit_length(8388608)!
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA secure_delete=ON;')!
	db.exec(if read { 'BEGIN' } else { 'BEGIN IMMEDIATE' })!
	tag := read_rows(db, 'PRAGMA application_id', [], 1)!
	version := read_rows(db, 'PRAGMA user_version', [], 1)!
	if action == 'create' {
		if tag != [['0']] || version != [['0']] || read_rows(db, 'SELECT 1 FROM sqlite_master LIMIT 1', [], 1)!.len != 0 {
			return error(refused)
		}
		db.exec(schema)!
	} else if tag != [['1213418837']] || (version != [['1']] && version != [['2']] && version != [['3']])
		|| read_rows(db, 'SELECT id FROM page', [], 1)! != [[w.key]] {
		return error(refused)
	}
	// Legacy notes remain usable with no stored highlight. Upgrade on
	// the first authorized write inside its rollback boundary.
	if version == [['1']] && !read {
		db.exec("ALTER TABLE notes ADD COLUMN selected TEXT NOT NULL DEFAULT ''; PRAGMA user_version=2;")!
	}
	if version != [['3']] && !read {
		db.exec(editor_schema)!
	}
	ok = true
	return db, t
}

fn page(db &sqlite.Connection) !Page {
	rows := read_rows(db, 'SELECT name,body,digest,units,rev,floor FROM page', [], 1)!
	if rows.len != 1 { return error(refused) }
	r := rows[0]
	p := Page{r[0], r[1], number(r[3])!, number(r[4])!, number(r[5])!}
	if !contracts.review_base(p.rev, p.floor, p.rev) || !safe(p.name) || !safe(p.body)
		|| p.units != units(p.body) || !contracts.review_size(true, p.units, p.body.len)
		|| model.sha(p.body) != r[2] {
		return error(refused)
	}
	return p
}

pub fn (w Editor) create(name string, markdown string) ! {
	if name.trim_space() == '' || name.len > 800 || name.len_utf8() > 200 || name.bytes().any(it < 32)
		|| !safe(name) || markdown.len > 2097152 || !safe(markdown) {
		return error(refused)
	}
	count := units(markdown)
	if !contracts.review_size(false, count, markdown.len) { return error(refused) }
	mut db, t := w.begin('create')!
	defer { db.close() }
	change(db, 'INSERT INTO page VALUES(?,?,?,?,?,1,1)', [w.key, name, markdown, model.sha(markdown),
		count.str()])!
	w.finish(db, t)!
}
