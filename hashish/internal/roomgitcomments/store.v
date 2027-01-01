module roomgitcomments

import hashish.internal.model
import hashish.internal.roomfs
import hashish.internal.roomgit
import hashish.internal.sqlite
import hashish.internal.storage
import json2
import os

const refused = 'Git comments unavailable'
const schema = "
CREATE TABLE scope (id TEXT PRIMARY KEY);
CREATE TABLE comments (
 id TEXT PRIMARY KEY, parent TEXT NOT NULL, anchor TEXT NOT NULL, body TEXT NOT NULL,
 owner TEXT NOT NULL, kind TEXT NOT NULL, name TEXT NOT NULL, at_ms INTEGER NOT NULL UNIQUE,
 state TEXT NOT NULL CHECK(state IN ('draft','open','resolved')), pending TEXT NOT NULL DEFAULT ''
);
CREATE INDEX thread ON comments(parent);
CREATE TABLE deliveries (
 owner TEXT NOT NULL, request TEXT NOT NULL, message TEXT NOT NULL, count INTEGER NOT NULL,
 PRIMARY KEY(owner,request)
);
CREATE UNIQUE INDEX pending_delivery ON deliveries(owner) WHERE length(message)>0;
PRAGMA application_id=1213418838;
PRAGMA user_version=1;"

pub struct Scope {
pub:
	root      string
	product   string
	session   string
	principal string
	machine   string
	kind      string
	name      string
	repo      roomgit.Host
	send      fn () bool @[required]
}

@[noinit]
pub struct Session {
	scope  Scope
	folder string
	key    string
	owner  string
	path   string
}

pub fn open(scope Scope) !Session {
	if !roomfs.valid_product(scope.product) || !roomfs.valid_room(scope.session)
		|| !model.valid_digest(scope.principal) || !model.plan_id(scope.machine)
		|| scope.kind !in ['person', 'agent'] || (scope.kind == 'agent' && scope.name != '')
		|| !os.is_abs_path(scope.root) || scope.root.contains_u8(0)
		|| !os.is_dir(scope.root) || os.is_link(scope.root) { return error(refused) }
	$if !windows {
		if os.lstat(scope.root)!.mode & 0o077 != 0 { return error(refused) }
	}
	folder := '/' + scope.repo.folder.join('/')
	key := model.sha(json2.encode([scope.product, scope.session, scope.machine, scope.repo.mount, folder]))
	owner := model.sha(json2.encode([key, scope.kind, scope.principal]))
	s := Session{scope, folder, key, owner, '.hashstack/git-comments-' + key[7..] + '.sqlite'}
	if !s.text(scope.name, 200) || !s.current(false) { return error(refused) }
	return s
}

fn (s Session) current(sending bool) bool {
	s.scope.repo.check() or { return false }
	return !sending || (s.scope.kind == 'person' && s.scope.send())
}

fn rows(db &sqlite.Connection, query string, args []string, limit int) ![][]string {
	return db.query_limited(query, args, limit, 8388608) or { return error(refused) }
}

fn one(db &sqlite.Connection, query string, args []string) ! {
	stmt := db.prepare(query) or { return error(refused) }
	defer { stmt.close() }
	stmt.insert_one(args, refused) or { return error(refused) }
}

fn many(db &sqlite.Connection, query string, args []string) ! {
	stmt := db.prepare(query) or { return error(refused) }
	defer { stmt.close() }
	stmt.delete_rows(args) or { return error(refused) }
}

// A transaction owns the snapshot from the author check to the final
// grant check. Closing without COMMIT rolls back even a cascading delete.
fn (s Session) begin(sending bool) !&sqlite.Connection {
	if !s.current(sending) { return error(refused) }
	mut db := storage.private_sqlite_writer(s.scope.root, s.path) or { return error(refused) }
	mut ok := false
	defer { if !ok { db.close() } }
	db.limit_length(8388608)!
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA secure_delete=ON; BEGIN IMMEDIATE;')!
	tag := rows(db, 'PRAGMA application_id', [], 1)!
	version := rows(db, 'PRAGMA user_version', [], 1)!
	if tag == [['0']] && version == [['0']] && rows(db, 'SELECT 1 FROM sqlite_master LIMIT 1', [], 1)!.len == 0 {
		db.exec(schema)!
		one(db, 'INSERT INTO scope VALUES(?)', [s.key])!
	} else if tag != [['1213418838']] || version != [['1']]
		|| rows(db, 'SELECT id FROM scope', [], 1)! != [[s.key]] {
		return error(refused)
	}
	ok = true
	return db
}

fn (s Session) commit(db &sqlite.Connection, sending bool) ! {
	if !s.current(sending) { return error(refused) }
	db.commit() or { return error(refused) }
}

// Reject a write that would make the bounded session list unreadable.
fn capacity(db &sqlite.Connection) ! {
	size := rows(db, 'SELECT count(*),coalesce(sum(length(cast(anchor as blob))+
		length(cast(body as blob))+length(cast(name as blob))+256),0) FROM comments', [], 1)![0]
	if size[0].int() > 3000 || size[1].i64() > 7340032 { return error(refused) }
}
