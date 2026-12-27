module chord

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { encode, parse_json, sorted_keys, valid_digest }
import hashish.internal.sqlite
import hashish.internal.storage { private_sqlite_reader, private_sqlite_writer }
import json2
import math
import time

pub const database = '.hashstack/vroom.sqlite'

pub struct Snapshot {
pub:
	id       string
	revision int
	docs     map[string]json2.Any
}

pub struct Receipt {
pub:
	revision  int
	duplicate bool
}

pub struct PairWrite {
pub:
	request_id  string
	fingerprint string
	put         map[string]json2.Any
}

pub struct Change {
pub:
	revision int
	put      map[string]json2.Any
	remove   []string
}

const pragmas = 'PRAGMA trusted_schema = OFF; PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;'

// A commit is the receipt and outbox header. Version rows are immutable,
// including tombstones. Heads only point to a version, never copy its body.
// A key always includes both the authorized scope and the object.
const schema_v1 = '
CREATE TABLE chord_commits (
  scope TEXT NOT NULL, object_id TEXT NOT NULL,
  revision INTEGER NOT NULL CHECK (revision BETWEEN 1 AND 2147483647),
  request_id TEXT NOT NULL, fingerprint TEXT NOT NULL,
  generation TEXT NOT NULL DEFAULT \'\',
  writes INTEGER NOT NULL CHECK (writes BETWEEN 1 AND 256),
  bytes INTEGER NOT NULL CHECK (bytes BETWEEN 1 AND 1048576),
  PRIMARY KEY(scope, object_id, revision),
  UNIQUE(scope, object_id, request_id)
) WITHOUT ROWID;
CREATE TABLE chord_versions (
  scope TEXT NOT NULL, object_id TEXT NOT NULL, revision INTEGER NOT NULL,
  name TEXT NOT NULL, retired INTEGER NOT NULL CHECK (retired IN (0,1)), body TEXT NOT NULL,
  PRIMARY KEY(scope, object_id, revision, name),
  FOREIGN KEY(scope, object_id, revision) REFERENCES chord_commits(scope, object_id, revision)
) WITHOUT ROWID;
CREATE TABLE chord_heads (
  scope TEXT NOT NULL, object_id TEXT NOT NULL, name TEXT NOT NULL, revision INTEGER NOT NULL,
  PRIMARY KEY(scope, object_id, name),
  FOREIGN KEY(scope, object_id, revision, name) REFERENCES chord_versions(scope, object_id, revision, name)
) WITHOUT ROWID;
CREATE INDEX chord_by_name ON chord_heads(scope, name, object_id, revision);
CREATE INDEX chord_history ON chord_versions(scope, object_id, name, revision);
PRAGMA user_version = 1;'

fn key(s string) ! {
	if s.len !in 1 .. 257 || !utf8.validate_str(s) || s.trim_space() == ''
		|| s.bytes().any(it < 32 || it == 127) {
		return error('Invalid Chord key')
	}
}

fn address(scope string, id string) ! {
	key(scope)!
	key(id)!
}

fn request(request_id string, fingerprint string) ! {
	key(request_id)!
	if !valid_digest(fingerprint) { return error('Invalid request fingerprint') }
}

fn number(text string) !int {
	n := text.int()
	if n < 1 || n.str() != text { return error('Invalid stored Chord number') }
	return n
}

fn body(text string) !json2.Any {
	if text.len > 1048576 || !utf8.validate_str(text) {
		return error('Invalid Chord document encoding')
	}
	return parse_json(text) or { return error('Invalid Chord document') }
}

// A file created by an uncommitted first write reads as an empty store.
// Refuse newer schemas and unrelated SQLite files without modifying them.
fn initialized(db &sqlite.Connection) !bool {
	versions := db.query('PRAGMA user_version', [])!
	if versions == [['1']] { return true }
	if versions == [['0']] && db.query('SELECT 1 FROM sqlite_master LIMIT 1', [])!.len == 0 {
		return false
	}
	return error('Unsupported Chord database version')
}

fn reader(root string) !(&sqlite.Connection, bool) {
	mut db := private_sqlite_reader(root, database)!
	mut ready := false
	defer { if !ready { db.close() } }
	db.exec('PRAGMA foreign_keys = ON; BEGIN;')!
	exists := initialized(db)!
	ready = true
	return db, exists
}

fn latest(db &sqlite.Connection, scope string, id string) !int {
	rows := db.query('SELECT revision FROM chord_commits
		WHERE scope = ? AND object_id = ? ORDER BY revision DESC LIMIT 1', [scope, id])!
	if rows.len == 0 { return 0 }
	return number(rows[0][0])!
}

fn prior_write(db &sqlite.Connection, scope string, id string, request_id string, fingerprint string) !(int, bool) {
	rows := db.query('SELECT revision, fingerprint FROM chord_commits
		WHERE scope = ? AND object_id = ? AND request_id = ?', [scope, id, request_id])!
	if rows.len == 0 { return 0, false }
	return number(rows[0][0])!, rows[0][1] == fingerprint
}

// Check before preparing derived state. commit repeats this under the write
// lock. The caller fingerprints the immutable input and signed-in actor,
// excluding derived values such as the local timestamp.
pub fn lookup(root string, scope string, id string, request_id string, fingerprint string) !Receipt {
	address(scope, id)!
	request(request_id, fingerprint)!
	mut view := read_view(root)!
	defer { view.close() }
	return view.lookup_valid(scope, id, request_id, fingerprint)
}

// Keep related receipts and their document head on a single SQLite snapshot.
pub fn (view ReadView) lookup(scope string, id string, request_id string, fingerprint string) !Receipt {
	address(scope, id)!
	request(request_id, fingerprint)!
	return view.lookup_valid(scope, id, request_id, fingerprint)
}

fn (view ReadView) lookup_valid(scope string, id string, request_id string, fingerprint string) !Receipt {
	if !view.ready { return Receipt{} }
	prior, same := prior_write(view.db, scope, id, request_id, fingerprint)!
	if prior != 0 && !same { return error('Request ID already in use') }
	return Receipt{prior, same}
}

struct Document {
	name    string
	retired string
	body    string
}

// json2 would silently coerce non-finite numbers to null and native times
// to strings. Reject these before encoding. The depth and minimum byte
// budget also bound recursive or shared inputs constructed by an adapter.
fn json_budget(value json2.Any, depth int, remaining int) !int {
	if depth > 64 || remaining <= 0 { return error('Chord document too deep or too large') }
	mut left := remaining - 1
	match value {
		string {
			if value.len > left || !utf8.validate_str(value) { return error('Invalid Chord string') }
			left -= value.len
		}
		f64, f32 {
			n := value.f64()
			if math.is_nan(n) || math.is_inf(n, 0) { return error('Expected a finite number') }
		}
		time.Time { return error('Expected JSON data') }
		[]json2.Any {
			for item in value { left = json_budget(item, depth + 1, left)! }
		}
		map[string]json2.Any {
			for name, item in value {
				if name.len > left || !utf8.validate_str(name) { return error('Invalid Chord JSON key') }
				left = json_budget(item, depth + 1, left - name.len)!
			}
		}
		else {}
	}
	return left
}

fn batch(put map[string]json2.Any, remove []string) !([]Document, int) {
	if put.len > 256 || remove.len > 256 || put.len + remove.len !in 1 .. 257 {
		return error('Expected 1 to 256 Chord documents')
	}
	mut docs := []Document{cap: put.len + remove.len}
	mut size := 0
	for name in sorted_keys(put.keys()) {
		key(name)!
		value := put[name]!
		json_budget(value, 0, 1048576 - size - name.len)!
		text := encode(value)
		if text.len > 1048576 - size - name.len { return error('Chord commit too large') }
		body(text)!
		docs << Document{name, '0', text}
		size += name.len + text.len
	}
	mut seen := map[string]bool{}
	for name in remove {
		key(name)!
		if name in put || name in seen { return error('Repeated Chord document') }
		seen[name] = true
		docs << Document{name, '1', ''}
		size += name.len
	}
	if !contracts.chord_page(0, size) { return error('Chord commit too large') }
	return docs, size
}

fn write_docs(db &sqlite.Connection, scope string, id string, revision string, docs []Document) ! {
	version := db.prepare('INSERT INTO chord_versions
		(scope,object_id,revision,name,retired,body) VALUES (?,?,?,?,?,?)')!
	defer { version.close() }
	head := db.prepare('INSERT OR REPLACE INTO chord_heads
		(scope,object_id,name,revision) VALUES (?,?,?,?)')!
	defer { head.close() }
	for doc in docs {
		version.insert_one([scope,id,revision,doc.name,doc.retired,doc.body], 'Missing Chord version')!
		head.insert_one([scope,id,doc.name,revision], 'Missing Chord head')!
	}
}

fn begin_write(root string) !&sqlite.Connection {
	mut db := private_sqlite_writer(root, database)!
	mut ready := false
	defer { if !ready { db.close() } }
	db.exec(pragmas + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	if !initialized(db)! { db.exec(schema_v1)! }
	ready = true
	return db
}

fn ensure_generations(db &sqlite.Connection) ! {
	// Extend legacy v1 receipts only inside a successful append. Earlier
	// writers can still append with the empty default. Readers rebuild
	// projections at unmarked revisions instead of trusting a stale cursor.
	if !has_generations(db)! {
		db.exec("ALTER TABLE chord_commits ADD COLUMN generation TEXT NOT NULL DEFAULT ''")!
	}
}

fn append_revision(db &sqlite.Connection, scope string, id string, revision int,
	request_id string, fingerprint string, docs []Document, size int) ! {
	stmt := db.prepare('INSERT INTO chord_commits
		(scope,object_id,revision,request_id,fingerprint,writes,bytes,generation)
		VALUES (?,?,?,?,?,?,?,hex(randomblob(16)))')!
	defer { stmt.close() }
	stmt.insert_one([scope,id,revision.str(),request_id,fingerprint,docs.len.str(),size.str()],
		'Missing Chord receipt')!
	write_docs(db, scope, id, revision.str(), docs)!
}

pub fn commit(root string, scope string, id string, expected int, request_id string, fingerprint string,
	put map[string]json2.Any, remove []string) !Receipt {
	return commit_checked(root, scope, id, expected, request_id, fingerprint, put, remove, fn () ! {})!
}

// Validate time-sensitive authorization after any writer contention, just
// before publication. The guard may read the committed view but must never
// write to Chord. A failed check rolls back the entire transaction.
pub fn commit_checked(root string, scope string, id string, expected int, request_id string, fingerprint string,
	put map[string]json2.Any, remove []string, guard fn () !, intent DeliveryIntent) !Receipt {
	address(scope, id)!
	request(request_id, fingerprint)!
	if expected < 0 { return error('Invalid expected revision') }
	docs, size := batch(put, remove)!
	mut db := begin_write(root)!
	defer { db.close() }
	prior, same := prior_write(db, scope, id, request_id, fingerprint)!
	head := latest(db, scope, id)!
	match contracts.chord_commit(expected, head, prior, same) {
		2 { return Receipt{prior, true} }
		1 {}
		else {
			if prior != 0 && !same { return error('Request ID already in use') }
			return error('Revision conflict')
		}
	}
	ensure_generations(db)!
	next := head + 1
	append_revision(db, scope, id, next, request_id, fingerprint, docs, size)!
	stage_delivery(db, scope, id, next, intent)!
	guard()!
	db.commit()!
	return Receipt{next, false}
}

// Publish two consecutive revisions of one object in one SQLite transaction.
// Both remain addressable by revision. A replay must match both original
// request IDs and fingerprints at those exact positions, even at a later head.
// The read-only guard runs under the writer lock for both publication and replay.
pub fn commit_pair(root string, scope string, id string, expected int, first PairWrite,
	second PairWrite, guard fn () !) !Receipt {
	return commit_pair_retiring(root, scope, id, expected, first, second, [], guard)!
}

// Only the second revision retires documents. A reader at the first
// revision can still reconstruct the old range and its summary.
pub fn commit_pair_retiring(root string, scope string, id string, expected int, first PairWrite,
	second PairWrite, retire []string, guard fn () !) !Receipt {
	address(scope, id)!
	request(first.request_id, first.fingerprint)!
	request(second.request_id, second.fingerprint)!
	if first.request_id == second.request_id { return error('Request ID already in use') }
	if expected < 0 || expected > 2147483645 { return error('Invalid expected revision') }
	first_docs, first_size := batch(first.put, [])!
	second_docs, second_size := batch(second.put, retire)!
	mut db := begin_write(root)!
	defer { db.close() }
	a, same_a := prior_write(db, scope, id, first.request_id, first.fingerprint)!
	b, same_b := prior_write(db, scope, id, second.request_id, second.fingerprint)!
	head := latest(db, scope, id)!
	action := contracts.chord_pair(expected, head, a, b, same_a, same_b)
	match action {
		1 {
			ensure_generations(db)!
			append_revision(db, scope, id, expected + 1, first.request_id, first.fingerprint,
				first_docs, first_size)!
			append_revision(db, scope, id, expected + 2, second.request_id, second.fingerprint,
				second_docs, second_size)!
		}
		2 {}
		else {
			if (a != 0 && !same_a) || (b != 0 && !same_b) {
				return error('Request ID already in use')
			}
			return error('Revision conflict')
		}
	}
	guard()!
	db.commit()!
	return Receipt{expected + 2, action == 2}
}
