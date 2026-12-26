module layout

import hashish.internal.contracts
import hashish.internal.model { LayoutConflict, digest, field, sorted_keys, str_field, strings_any, valid_principal }
import hashish.internal.schema { catalog_blank, schema_integer }
import hashish.internal.sqlite
import hashish.internal.storage { private_sqlite_reader, private_sqlite_path, private_sqlite_writer }
import json2
import os
import time

// The primary product holds one shared board per exact authorized portfolio.
// Layout never changes catalog records, comment targets or decision digests.
pub const database = '.hashstack/layout.sqlite'
const pragmas = 'PRAGMA trusted_schema = OFF; PRAGMA busy_timeout = 5000;'
const layout_schema = '
CREATE TABLE IF NOT EXISTS positions (
  board TEXT NOT NULL, product TEXT NOT NULL,
  x INTEGER NOT NULL CHECK(x BETWEEN -100000 AND 100000),
  y INTEGER NOT NULL CHECK(y BETWEEN -100000 AND 100000),
  revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647),
  actor TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(board, product)
);
CREATE TABLE IF NOT EXISTS connections (
  board TEXT NOT NULL, a TEXT NOT NULL, b TEXT NOT NULL CHECK(a < b),
  active INTEGER NOT NULL CHECK(active IN (0,1)),
  revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647),
  actor TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(board, a, b)
);'

// Older boards have no revisions. Reads must work before the first write,
// including on a read-only store. Upgrade both tables in the edit transaction.
// The migration default is for existing rows only. Block older binaries from
// resetting a changed item to 1 with an unversioned INSERT OR REPLACE.
const upgrade = "
ALTER TABLE positions ADD COLUMN revision INTEGER NOT NULL DEFAULT 1 CHECK(revision BETWEEN 1 AND 2147483647);
ALTER TABLE connections ADD COLUMN revision INTEGER NOT NULL DEFAULT 1 CHECK(revision BETWEEN 1 AND 2147483647);
CREATE TRIGGER protect_position BEFORE INSERT ON positions
WHEN NEW.revision = 1 AND EXISTS(SELECT 1 FROM positions WHERE board = NEW.board AND product = NEW.product)
BEGIN SELECT RAISE(ABORT, 'Position already exists'); END;
CREATE TRIGGER protect_connection BEFORE INSERT ON connections
WHEN NEW.revision = 1 AND EXISTS(SELECT 1 FROM connections WHERE board = NEW.board AND a = NEW.a AND b = NEW.b)
BEGIN SELECT RAISE(ABORT, 'Connection already exists'); END;"

fn versioned(db &sqlite.Connection) !bool {
	positions := db.query("SELECT 1 FROM pragma_table_info('positions') WHERE name='revision'", [])!
	edges := db.query("SELECT 1 FROM pragma_table_info('connections') WHERE name='revision'", [])!
	if positions.len != edges.len { return error('Incomplete map layout schema') }
	return positions.len == 1
}

fn stored_revision(raw string) !int {
	value := raw.i64()
	if value.str() != raw || value == 0 || !contracts.layout_version(value, 0) {
		return error('Invalid stored layout revision')
	}
	return int(value)
}

fn scope(products []string) !string {
	if products.len !in 1 .. 17 { return error('Expected 1 to 16 products') }
	ids := sorted_keys(products)
	for i, id in ids {
		if id.len > 128 || catalog_blank(id) || id.contains('\x00') || (i > 0 && ids[i - 1] == id) {
			return error('Invalid or duplicate product ID')
		}
	}
	return digest(strings_any(ids))
}

fn coordinate(value json2.Any) !string {
	n, outside := schema_integer(value)
	if !contracts.layout_coordinate(n, outside) {
		return error('Expected an integer coordinate between -100000 and 100000')
	}
	return n.str()
}

fn edit(products []string, args map[string]json2.Any) !(string, []string) {
	action := str_field(args, 'action')
	id := str_field(args, 'id')
	mut a := str_field(args, 'from')
	mut b := str_field(args, 'to')
	if !contracts.layout_edit(action, args.len, id in products, a in products && b in products, a == b) {
		return error('Invalid layout operation or product')
	}
	if action == 'move' {
		x := coordinate(field(args, 'x'))!
		y := coordinate(field(args, 'y'))!
		return 'INSERT OR REPLACE INTO positions(board,product,x,y,actor,at,revision) VALUES (?,?,?,?,?,?,?)',
			[id, x, y]
	}
	// An undirected pair has one row even when two people connect in
	// opposite directions. Disconnection updates that same row.
	if a > b { a, b = b, a }
	active := if action == 'connect' { '1' } else { '0' }
	return 'INSERT OR REPLACE INTO connections(board,a,b,active,actor,at,revision) VALUES (?,?,?,?,?,?,?)',
		[a, b, active]
}

fn empty() json2.Any {
	return {
		'positions':   json2.Any([]json2.Any{})
		'connections': json2.Any([]json2.Any{})
	}
}

fn snapshot(db &sqlite.Connection, board string, products []string, has_revision bool) !json2.Any {
	rev := if has_revision { 'revision' } else { '1' }
	mut removed := []json2.Any{}
	mut positions := []json2.Any{}
	mut connections := []json2.Any{}
	for row in db.query('SELECT product,x,y,${rev} FROM positions WHERE board = ? ORDER BY product', [board])! {
		x, y := row[1].i64(), row[2].i64()
		if row[0] !in products || x.str() != row[1] || y.str() != row[2]
			|| !contracts.layout_coordinate(x, 0) || !contracts.layout_coordinate(y, 0) {
			return error('Invalid stored position')
		}
		positions << json2.Any({
			'id': json2.Any(row[0])
			'x':  x
			'y':  y
			'revision': stored_revision(row[3])!
		})
	}
	for row in db.query('SELECT a,b,active,${rev} FROM connections WHERE board = ? ORDER BY a,b', [board])! {
		if row[0] !in products || row[1] !in products || row[0] >= row[1] {
			return error('Invalid stored connection')
		}
		pair := json2.Any({
			'from': json2.Any(row[0])
			'to': row[1]
			'revision': stored_revision(row[3])!
		})
		match row[2] {
			'1' { connections << pair }
			'0' { removed << pair }
			else { return error('Invalid stored connection state') }
		}
	}
	mut result := {
		'positions':   json2.Any(positions)
		'connections': json2.Any(connections)
	}
	if removed.len > 0 { result['removed'] = json2.Any(removed) }
	return result
}

pub fn read(root string, products []string) !json2.Any {
	board := scope(products)!
	path := private_sqlite_path(root, database)!
	if !os.exists(path) { return empty() }
	mut db := private_sqlite_reader(root, database)!
	defer { db.close() }
	db.exec(pragmas + 'BEGIN;')!
	// A first writer may still be committing both the schema and the edit.
	if db.query('SELECT 1 FROM sqlite_master LIMIT 1', [])!.len == 0 { return empty() }
	return snapshot(db, board, products, versioned(db)!)!
}

// Compare only the target row under the same write lock as the insert.
// Disconnected pairs keep their revision across restarts and reconnects.
fn current_revision(db &sqlite.Connection, board string, move bool, values []string) !int {
	rows := if move {
		db.query('SELECT revision FROM positions WHERE board=? AND product=?', [board, values[0]])!
	} else {
		db.query('SELECT revision FROM connections WHERE board=? AND a=? AND b=?',
			[board, values[0], values[1]])!
	}
	if rows.len == 0 { return 0 }
	return stored_revision(rows[0][0])!
}

pub fn apply(root string, products []string, actor string, args map[string]json2.Any) !json2.Any {
	agent, user := actor.split_once('@') or { return error('Expected a signed-in layout actor') }
	if agent.len !in 1 .. 65 || agent[0] < `a` || agent[0] > `z`
		|| !agent.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`-`, `_`, `.`])
		|| !valid_principal(user) {
		return error('Invalid layout actor')
	}
	board := scope(products)!
	sql, values := edit(products, args)!
	submitted, outside := schema_integer(field(args, 'revision'))
	if !contracts.layout_version(submitted, outside) { return error('Invalid layout revision') }
	mut db := private_sqlite_writer(root, database)!
	defer { db.close() }
	db.exec(pragmas + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	db.exec(layout_schema)!
	if !versioned(db)! { db.exec(upgrade)! }
	current := current_revision(db, board, str_field(args, 'action') == 'move', values)!
	next := contracts.layout_next(current, int(submitted))
	if next == -1 { return LayoutConflict{} }
	if next == 0 { return error('Layout revision unavailable') }
	stmt := db.prepare(sql)!
	defer { stmt.close() }
	at := time.utc().format_ss_milli().replace(' ', 'T') + 'Z'
	stmt.insert_one([board, values[0], values[1], values[2], actor, at, next.str()], 'Layout edit was not recorded')!
	result := snapshot(db, board, products, true)!
	db.commit()!
	return result
}
