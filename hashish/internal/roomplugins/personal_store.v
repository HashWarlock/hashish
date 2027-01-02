module roomplugins

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { digest, parse_json, valid_principal }
import hashish.internal.storage { private_sqlite_path, private_sqlite_reader, private_sqlite_writer }
import json2
import os

const personal_database = '.hashstack/personal-preferences.sqlite'
const personal_table = 'CREATE TABLE personal_preferences (' +
	'scope TEXT PRIMARY KEY NOT NULL CHECK(length(scope) = 71), ' +
	'version INTEGER NOT NULL CHECK(version BETWEEN 1 AND 9007199254740991), ' +
	'revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647), ' +
	'payload TEXT NOT NULL CHECK(length(CAST(payload AS BLOB)) BETWEEN 1 AND 4096)' +
	') WITHOUT ROWID'

struct PersonalRow {
	version  i64
	revision int
	value    json2.Any = json2.null
}

fn personal_scope(root string, user string, key string) !string {
	if root == '' || root.contains('\x00') || !utf8.validate_str(root) || os.is_link(root) {
		return error(personal_invalid)
	}
	return digest({ 'user': json2.Any(user), 'preference': json2.Any(key) })
}

fn personal_initialized(db PreferenceQuery) !bool {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='personal_preferences'
		AND sql=? THEN 1 ELSE 0 END FROM sqlite_master LIMIT 2", [personal_table])!
	if version == [['0']] && app == [['0']] && schema.len == 0 { return false }
	if version != [['1']] || app != [['1213419601']] || schema != [['1']] {
		return error(personal_invalid)
	}
	return true
}

// Validate the envelope independently of the installed schema. An older
// declaration must still recognize and preserve a newer row.
fn personal_row(db PreferenceQuery, scope string) !PersonalRow {
	rows := db.query("SELECT
		CASE WHEN typeof(version)='integer' THEN version ELSE 0 END,
		CASE WHEN typeof(revision)='integer' THEN revision ELSE 0 END,
		CASE WHEN typeof(payload)='text' AND length(CAST(payload AS BLOB)) BETWEEN 1 AND 4096
			THEN payload ELSE '' END
		FROM personal_preferences WHERE scope=? LIMIT 2", [scope])!
	if rows.len == 0 { return PersonalRow{} }
	if rows.len != 1 || rows[0].len != 3 { return error(personal_invalid) }
	row := rows[0]
	version := row[0].i64()
	revision := row[1].i64()
	if version < 1 || version > 9007199254740991 || version.str() != row[0]
		|| revision < 1 || revision > 2147483647 || revision.str() != row[1]
		|| !discovery_json(row[2], 4096, 12) {
		return error(personal_invalid)
	}
	value := parse_json(row[2])!
	if json2.encode(value) != row[2] { return error(personal_invalid) }
	return PersonalRow{version, int(revision), value}
}

fn personal_read(root string, scope string) !PersonalRow {
	path := private_sqlite_path(root, personal_database)!
	if !os.exists(path) { return PersonalRow{} }
	mut db := private_sqlite_reader(root, personal_database)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !personal_initialized(db)! { return PersonalRow{} }
	return personal_row(db, scope)!
}

fn (d PersonalDefinition) save(root string, scope string, version i64, value json2.Any,
	expected i64) !PersonalRow {
	payload := json2.encode(value)
	if !discovery_json(payload, 4096, 12) { return error(personal_invalid) }
	mut db := private_sqlite_writer(root, personal_database)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;
		PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !personal_initialized(db)! {
		db.exec(personal_table + '; PRAGMA application_id=1213419601; PRAGMA user_version=1;')!
	}
	current := personal_row(db, scope)!
	accepted := contracts.personal_value(d.version, version, d.accepts(value))
	next := contracts.personal_next(accepted, version, current.version, current.revision, expected)
	if next == 0 { return error(personal_conflict) }
	stmt := db.prepare('INSERT OR REPLACE INTO personal_preferences(scope,version,revision,payload)
		VALUES(?,?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([scope, version.str(), next.str(), payload], personal_invalid)!
	row := personal_row(db, scope)!
	if row.version != version || row.revision != next || json2.encode(row.value) != payload
		|| !d.accepts(row.value) { return error(personal_invalid) }
	db.commit()!
	return row
}

// Read the whole signed-in page from one SQLite snapshot. Language,
// theme and transcript detail cannot straddle two independent commits.
pub fn page_preferences(root string, user string) !map[string]json2.Any {
	if !valid_principal(user) { return error(personal_invalid) }
	definitions := personal_definitions()
	mut out := map[string]json2.Any{}
	mut scopes := map[string]string{}
	for d in definitions {
		// Command arguments are private to the explicit preference
		// read. They do not belong in page or presentation snapshots.
		if d.key == commands_key || !d.registered() { continue }
		scopes[d.key] = personal_scope(root, user, d.key)!
		out[d.key] = d.response(PersonalRow{})
	}
	path := private_sqlite_path(root, personal_database)!
	if !os.exists(path) { return out }
	mut db := private_sqlite_reader(root, personal_database)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !personal_initialized(db)! { return out }
	for d in definitions {
		scope := scopes[d.key] or { continue }
		out[d.key] = d.response(personal_row(db, scope)!)
	}
	return out
}
