module readmarks

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { digest, valid_principal }
import hashish.internal.roomfs
import hashish.internal.sqlite
import hashish.internal.storage { private_sqlite_path, private_sqlite_reader, private_sqlite_writer }
import json2
import os

const database = '.hashstack/readmarks.sqlite'
const storage_error = 'Cannot read or save Vroom read marks'
const invalid = 'Invalid Vroom read mark'
const table = 'CREATE TABLE read_marks (' +
	'scope TEXT NOT NULL CHECK(length(scope)=71), ' +
	'room TEXT NOT NULL CHECK(length(CAST(room AS BLOB))=36), ' +
	'answer INTEGER NOT NULL CHECK(typeof(answer)=\'integer\' AND answer BETWEEN 1 AND 2147483647), ' +
	'PRIMARY KEY(scope,room)) WITHOUT ROWID'

// The engine supplies the authenticated principal and approved product.
// Keep product names and even principal digests out of the private store.
fn viewer_scope(root string, product string, user string) !string {
	if root == '' || root.contains('\x00') || !utf8.validate_str(root) || os.is_link(root)
		|| !roomfs.valid_product(product) || !valid_principal(user) {
		return error('Invalid Vroom read mark scope')
	}
	return digest({
		'product': json2.Any(product)
		'user':    json2.Any(user)
	})
}

// Only initialize an empty database. Reject foreign schemas, unexpected
// triggers and unsupported versions before reading or attempting a write.
fn initialized(db &sqlite.Connection) !bool {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='read_marks' AND sql=?
		THEN 1 ELSE 0 END FROM sqlite_master LIMIT 2", [table])!
	if version == [['0']] && app == [['0']] && schema.len == 0 { return false }
	if version != [['1']] || app != [['1213420109']] || schema != [['1']] {
		return error(invalid)
	}
	return true
}

fn snapshot(db &sqlite.Connection, scope string, id string) !map[string]int {
	// Restrict the selected values before the SQLite adapter copies them.
	// A damaged row must never turn into an absent or lower mark.
	mut sql := "SELECT
		CASE WHEN typeof(room)='text' AND length(CAST(room AS BLOB))=36 THEN room ELSE '' END,
		CASE WHEN typeof(answer)='integer' AND answer BETWEEN 1 AND 2147483647 THEN answer ELSE 0 END
		FROM read_marks WHERE scope=?"
	mut args := [scope]
	if id != '' {
		sql += ' AND room=?'
		args << id
	}
	mut marks := map[string]int{}
	for row in db.query(sql, args)! {
		room := row[0]
		answer := row[1].i64()
		if !roomfs.valid_room(room) || (id != '' && room != id) || room in marks
			|| answer < 1 || answer > 2147483647 || answer.str() != row[1] {
			return error(invalid)
		}
		marks[room] = int(answer)
	}
	return marks
}

fn stored(root string, scope string, id string) !map[string]int {
	path := private_sqlite_path(root, database)!
	if !os.exists(path) { return map[string]int{} }
	mut db := private_sqlite_reader(root, database)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !initialized(db)! { return map[string]int{} }
	return snapshot(db, scope, id)!
}

// read returns this viewer's marks without creating a database or touching
// shared Vroom revisions. Missing rooms have no acknowledged answer.
pub fn read(root string, product string, user string) !map[string]int {
	scope := viewer_scope(root, product, user)!
	return stored(root, scope, '') or { return error(storage_error) }
}

fn save(root string, scope string, id string, answer int) !int {
	mut db := private_sqlite_writer(root, database)!
	// Take the writer lock before reading the mark. A failed insert or
	// failed readback rolls back the schema and row on close.
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !initialized(db)! {
		db.exec(table + '; PRAGMA application_id=1213420109; PRAGMA user_version=1;')!
	}
	current := snapshot(db, scope, id)!
	previous := current[id] or { 0 }
	next := contracts.read_mark_next(previous, answer)
	if next > previous {
		stmt := db.prepare('INSERT INTO read_marks(scope,room,answer) VALUES(?,?,?)
			ON CONFLICT(scope,room) DO UPDATE SET answer=excluded.answer
			WHERE excluded.answer>read_marks.answer')!
		defer { stmt.close() }
		stmt.insert_one([scope, id, next.str()], storage_error)!
		saved := snapshot(db, scope, id)!
		if saved[id] or { 0 } != next { return error(invalid) }
	}
	db.commit()!
	return next
}

// advance receives an answer revision resolved by the authorized host.
// An empty transcript and a stale acknowledgement never create a zero row
// or move another tab's mark backwards.
pub fn advance(root string, product string, user string, id string, answer int) !int {
	scope := viewer_scope(root, product, user)!
	if !roomfs.valid_room(id) || answer < 0 { return error(invalid) }
	if answer == 0 {
		marks := stored(root, scope, id) or { return error(storage_error) }
		return marks[id] or { 0 }
	}
	return save(root, scope, id, answer) or { return error(storage_error) }
}
