module roomplugins

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { digest, valid_principal }
import hashish.internal.storage { private_sqlite_path, private_sqlite_reader, private_sqlite_writer }
import json2
import os

pub const preference_conflict = 'Plugin revision conflict'
const preference_database = '.hashstack/plugin-preferences.sqlite'
const preference_storage_error = 'Cannot read or save plugin preferences'
const preference_invalid = 'Invalid plugin preferences'

// A scope has one current row, even after a reset to no overrides. The
// revision must keep increasing so stale tabs cannot undo that reset.
struct PreferenceRecord {
	revision int
	switches map[string]bool
}

const preference_table = 'CREATE TABLE plugin_preferences (' +
	'scope TEXT PRIMARY KEY NOT NULL CHECK(length(scope) = 71), ' +
	'revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647), ' +
	'switches TEXT NOT NULL CHECK(length(CAST(switches AS BLOB)) BETWEEN 2 AND 128)' +
	') WITHOUT ROWID'

fn preference_scope(root string, product string, user string) !string {
	if root == '' || root.contains('\x00') || !utf8.validate_str(root) || os.is_link(root)
		|| !valid_principal(user) || product.len !in 1 .. 129 || !utf8.validate_str(product)
		|| product.bytes().any(it < 32 || it == 127) || product.runes().all(plugin_space(it)) {
		return error('Invalid plugin preference scope')
	}
	// Neither a product name nor even the sign-in principal digest appears
	// in a filename or database row. The engine supplies both identities.
	return digest({
		'product': json2.Any(product)
		'user':    json2.Any(user)
	})
}

fn preference_payload(switches map[string]bool) !string {
	if switches.len > 3 || !switches.keys().all(preference_name(it))
		|| !preference_consistent(switches) {
		return error(preference_invalid)
	}
	return json2.encode(switches)
}

interface PreferenceQuery {
	query(statement string, args []string) ![][]string
}

// Do not initialize unrelated files, silently accept a schema upgrade, or
// write through unexpected triggers. A first write may have rolled back
// before either header or schema became visible.
fn preference_initialized(db PreferenceQuery) !bool {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='plugin_preferences'
		AND sql=? THEN 1 ELSE 0 END FROM sqlite_master LIMIT 2", [preference_table])!
	if version == [['0']] && app == [['0']] && schema.len == 0 { return false }
	if version != [['1']] || app != [['1213419600']] || schema != [['1']] {
		return error(preference_invalid)
	}
	return true
}

fn preference_snapshot(db PreferenceQuery, scope string) !PreferenceRecord {
	// Check storage classes and bound bytes before the SQLite adapter
	// converts the two returned columns to strings.
	rows := db.query("SELECT
		CASE WHEN typeof(revision)='integer' THEN revision ELSE 0 END,
		CASE WHEN typeof(switches)='text' AND length(CAST(switches AS BLOB)) BETWEEN 2 AND 128
			THEN switches ELSE '' END
		FROM plugin_preferences WHERE scope=? LIMIT 2", [scope])!
	if rows.len == 0 { return PreferenceRecord{} }
	if rows.len != 1 { return error(preference_invalid) }
	row := rows[0]
	revision := row[0].i64()
	if revision < 1 || revision > 2147483647 || revision.str() != row[0] {
		return error(preference_invalid)
	}
	values := json2.decode[map[string]bool](row[1], strict: true) or { return error(preference_invalid) }
	// Duplicate keys, hidden trailing bytes, coercion and noncanonical
	// encodings cannot round-trip to the exact format the writer emits.
	if preference_payload(values)! != row[1] { return error(preference_invalid) }
	return PreferenceRecord{ revision: int(revision), switches: values }
}

fn stored_preferences(root string, scope string) !PreferenceRecord {
	path := private_sqlite_path(root, preference_database)!
	if !os.exists(path) { return PreferenceRecord{} }
	mut db := private_sqlite_reader(root, preference_database)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !preference_initialized(db)! { return PreferenceRecord{} }
	return preference_snapshot(db, scope)!
}

fn read_preferences(root string, product string, user string) !PreferenceRecord {
	scope := preference_scope(root, product, user)!
	return stored_preferences(root, scope) or { return error(preference_storage_error) }
}

fn replace_preferences(root string, scope string, expected int, payload string) !PreferenceRecord {
	mut db := private_sqlite_writer(root, preference_database)!
	// Closing an uncommitted connection rolls back schema and row together.
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !preference_initialized(db)! {
		db.exec(preference_table + '; PRAGMA application_id=1213419600; PRAGMA user_version=1;')!
	}
	current := preference_snapshot(db, scope)!
	if !contracts.plugin_revision(current.revision, expected) { return error(preference_conflict) }
	next := current.revision + 1
	stmt := db.prepare('INSERT OR REPLACE INTO plugin_preferences(scope,revision,switches)
		VALUES(?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([scope, next.str(), payload], preference_storage_error)!
	record := preference_snapshot(db, scope)!
	if record.revision != next || preference_payload(record.switches)! != payload {
		return error(preference_storage_error)
	}
	db.commit()!
	return record
}

fn write_preferences(root string, product string, user string, expected int, switches map[string]bool) !PreferenceRecord {
	scope := preference_scope(root, product, user)!
	payload := preference_payload(switches)!
	if expected < 0 || expected >= 2147483647 { return error(preference_conflict) }
	return replace_preferences(root, scope, expected, payload) or {
		if err.msg() == preference_conflict { return err }
		return error(preference_storage_error)
	}
}
