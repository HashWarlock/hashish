module layout

import hashish.internal.contracts
import hashish.internal.model { digest, field, sorted_keys, str_field, strings_any, valid_principal }
import hashish.internal.schema { catalog_blank, schema_integer }
import hashish.internal.sqlite
import hashish.internal.storage { connect_sqlite, private_sqlite_path, private_sqlite_writer }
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
  actor TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(board, product)
);
CREATE TABLE IF NOT EXISTS connections (
  board TEXT NOT NULL, a TEXT NOT NULL, b TEXT NOT NULL CHECK(a < b),
  active INTEGER NOT NULL CHECK(active IN (0,1)),
  actor TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY(board, a, b)
);'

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
		return 'INSERT OR REPLACE INTO positions(board,product,x,y,actor,at) VALUES (?,?,?,?,?,?)',
			[id, x, y]
	}
	// An undirected pair has one row even when two people connect in
	// opposite directions. Disconnection updates that same row.
	if a > b { a, b = b, a }
	active := if action == 'connect' { '1' } else { '0' }
	return 'INSERT OR REPLACE INTO connections(board,a,b,active,actor,at) VALUES (?,?,?,?,?,?)',
		[a, b, active]
}

fn empty() json2.Any {
	return {
		'positions':   json2.Any([]json2.Any{})
		'connections': json2.Any([]json2.Any{})
	}
}

fn snapshot(db &sqlite.Connection, board string, products []string) !json2.Any {
	mut positions := []json2.Any{}
	mut connections := []json2.Any{}
	for row in db.query('SELECT product,x,y FROM positions WHERE board = ? ORDER BY product', [board])! {
		x, y := row[1].i64(), row[2].i64()
		if row[0] !in products || x.str() != row[1] || y.str() != row[2]
			|| !contracts.layout_coordinate(x, 0) || !contracts.layout_coordinate(y, 0) {
			return error('Invalid stored position')
		}
		positions << json2.Any({
			'id': json2.Any(row[0])
			'x':  x
			'y':  y
		})
	}
	for row in db.query('SELECT a,b FROM connections WHERE board = ? AND active = 1 ORDER BY a,b', [board])! {
		if row[0] !in products || row[1] !in products || row[0] >= row[1] {
			return error('Invalid stored connection')
		}
		connections << json2.Any({
			'from': json2.Any(row[0])
			'to':   row[1]
		})
	}
	return {
		'positions':   json2.Any(positions)
		'connections': json2.Any(connections)
	}
}

pub fn read(root string, products []string) !json2.Any {
	board := scope(products)!
	path := private_sqlite_path(root, database)!
	if !os.exists(path) { return empty() }
	mut db := connect_sqlite(path, storage.sqlite_read_only)!
	defer { db.close() }
	db.exec(pragmas + 'BEGIN;')!
	// A first writer may still be committing both the schema and the edit.
	if db.query('SELECT 1 FROM sqlite_master LIMIT 1', [])!.len == 0 { return empty() }
	return snapshot(db, board, products)!
}

// Apply a single edit to the latest committed state. Edits to distinct nodes
// and pairs compose. For the same node or pair the last commit wins.
pub fn apply(root string, products []string, actor string, args map[string]json2.Any) !json2.Any {
	agent, user := actor.split_once('@') or { return error('Expected a signed-in layout actor') }
	if agent.len !in 1 .. 65 || agent[0] < `a` || agent[0] > `z`
		|| !agent.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [`-`, `_`, `.`])
		|| !valid_principal(user) {
		return error('Invalid layout actor')
	}
	board := scope(products)!
	sql, values := edit(products, args)!
	mut db := private_sqlite_writer(root, database)!
	defer { db.close() }
	db.exec(pragmas + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	db.exec(layout_schema)!
	stmt := db.prepare(sql)!
	defer { stmt.close() }
	at := time.utc().format_ss_milli().replace(' ', 'T') + 'Z'
	stmt.insert_one([board, values[0], values[1], values[2], actor, at], 'Layout edit was not recorded')!
	result := snapshot(db, board, products)!
	db.commit()!
	return result
}
