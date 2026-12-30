module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage { private_sqlite_path, private_sqlite_reader, private_sqlite_writer }
import json2
import os

// One immutable product manifest projection per transaction. Source checks
// remain scoped to a person. These installed records are shared by the
// authorized owners of a product. No ticket, working copy or credential.
const publication_path = '.hashstack/source-publications.sqlite'
const publication_schema = 'CREATE TABLE publications (' +
	'scope TEXT PRIMARY KEY NOT NULL CHECK(length(scope)=71), ' +
	'revision INTEGER NOT NULL CHECK(revision BETWEEN 1 AND 2147483647), ' +
	'payload TEXT NOT NULL CHECK(length(CAST(payload AS BLOB)) BETWEEN 2 AND 1048576)' +
	') WITHOUT ROWID'
const publication_unavailable = 'Plugin publication unavailable'
const publication_changed = 'Plugin inventory changed. Check again.'

struct PublicationItem {
	key      string
	request  string
	artifact string
	manifest string
	digest   string
	name     string
	revision int
	pinned   bool
	enabled  bool
	required bool
}

struct PublicationSnapshot {
	revision int
	items    []PublicationItem
}

fn (snap PublicationSnapshot) by_key(key string) ?PublicationItem {
	for item in snap.items {
		if key == item.key { return item }
	}
	return none
}

fn (snap PublicationSnapshot) by_name(name string) ?PublicationItem {
	for item in snap.items {
		if item.name == name { return item }
	}
	return none
}

fn publication_header(db PreferenceQuery) !bool {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	schema := db.query("SELECT CASE WHEN type='table' AND name='publications' AND sql=? THEN 1 ELSE 0 END
		FROM sqlite_master LIMIT 2", [publication_schema])!
	if version == [['0']] && app == [['0']] && schema.len == 0 { return false }
	if version != [['1']] || app != [['1213419654']] || schema != [['1']] {
		return error(publication_unavailable)
	}
	return true
}

fn (item PublicationItem) validate() ! {
	if !source_request_matches(item.key, item.request) || !source_artifact(item.key, source_body(item.artifact)!)
		|| item.digest != model.sha(item.manifest) || (item.required && !item.enabled) {
		return error(publication_unavailable)
	}
	if !item.key.starts_with('dir:') {
		pin := source_pin(item.request, source_body(item.artifact)!)!
		if pin.source != item.key { return error(publication_unavailable) }
	}
	source_object(item.manifest, plugin_file_bytes)!
	meta := read_manifest(item.manifest, false)
	if meta.problem != '' || 'unknown' in meta.warnings || meta.name != item.name || reserved_name(meta.name) || meta.requires.len > 256 {
		return error(publication_unavailable)
	}
}

fn publication_snapshot(db PreferenceQuery, scope string) !PublicationSnapshot {
	rows := db.query("SELECT revision,CASE WHEN typeof(payload)='text' AND
		length(CAST(payload AS BLOB)) BETWEEN 2 AND 1048576 THEN payload ELSE '' END
		FROM publications WHERE scope=? LIMIT 2", [scope])!
	if rows.len == 0 { return PublicationSnapshot{} }
	if rows.len != 1 || rows[0].len != 2 { return error(publication_unavailable) }
	rev := rows[0][0].int()
	payload := rows[0][1]
	if rev < 1 || rev.str() != rows[0][0] || !discovery_json(payload, 1048576, 5) {
		return error(publication_unavailable)
	}
	items := json2.decode[[]PublicationItem](payload, strict: true)!
	if items.len > 256 || json2.encode(items) != payload { return error(publication_unavailable) }
	mut names := map[string]bool{}
	mut last := ''
	for item in items {
		if item.key <= last || item.name in names || item.revision < 1 || item.revision > rev {
			return error(publication_unavailable)
		}
		item.validate()!
		names[item.name] = true
		last = item.key
	}
	loaded := PublicationSnapshot{rev, items}
	if !loaded.required_intact() { return error(publication_unavailable) }
	return loaded
}

fn (s &PublicationHost) read_snapshot() !PublicationSnapshot {
	path := private_sqlite_path(s.root, publication_path)!
	if !os.exists(path) { return PublicationSnapshot{} }
	mut db := private_sqlite_reader(s.root, publication_path)!
	defer { db.close() }
	db.exec('BEGIN')!
	if !publication_header(db)! { return PublicationSnapshot{} }
	return publication_snapshot(db, s.scope)!
}

// Bind the update to the exact old contents as well as the revision.
// The final authority check runs while the writer holds the SQLite lock.
fn (mut s PublicationHost) commit_snapshot(items []PublicationItem, changes int) ! {
	if !s.authorized() || s.state.revision >= 2147483647 || items.len > 256 {
		return error(publication_unavailable)
	}
	mut next := items.clone()
	next.sort(a.key < b.key)
	payload := json2.encode(next)
	if payload.len > 1048576 { return error(publication_unavailable) }
	mut db := private_sqlite_writer(s.root, publication_path)!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;')!
	if !publication_header(db)! {
		db.exec(publication_schema + '; PRAGMA application_id=1213419654; PRAGMA user_version=1;')!
	}
	actual := publication_snapshot(db, s.scope)!
	if !contracts.publication_commit(s.authorized(), s.state.revision, actual.revision,
		actual.items == s.state.items, changes, next.len) {
		return error(publication_changed)
	}
	stmt := db.prepare('INSERT OR REPLACE INTO publications(scope,revision,payload) VALUES(?,?,?)')!
	defer { stmt.close() }
	stmt.insert_one([s.scope, (actual.revision + 1).str(), payload], publication_unavailable)!
	verified := publication_snapshot(db, s.scope)!
	if verified.revision != actual.revision + 1 || verified.items != next || !s.authorized() {
		return error(publication_unavailable)
	}
	db.commit()!
	s.state = verified
}
