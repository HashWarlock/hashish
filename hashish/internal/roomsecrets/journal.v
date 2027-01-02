module roomsecrets

import hashish.internal.contracts
import hashish.internal.keystore
import hashish.internal.sqlite
import hashish.internal.storage
import os

// A separate directory guard spans SQL commits and keychain calls. The
// key custodian locks the host root, never this metadata directory.
struct Journal {
	host  Host
	grant Grant
	guard keystore.MigrationGuard
mut:
	db &sqlite.Connection
}

const schema = 'PRAGMA busy_timeout=5000; PRAGMA trusted_schema=OFF; PRAGMA synchronous=FULL;
	CREATE TABLE IF NOT EXISTS selection (
		id INTEGER PRIMARY KEY CHECK(id=1), stage TEXT NOT NULL,
		active TEXT NOT NULL, fingerprint TEXT NOT NULL, other TEXT NOT NULL, second TEXT NOT NULL,
		cursor TEXT NOT NULL);
	CREATE TABLE IF NOT EXISTS items (
		token TEXT PRIMARY KEY, thing TEXT NOT NULL, vault TEXT NOT NULL,
		slot TEXT UNIQUE NOT NULL, parts TEXT NOT NULL) WITHOUT ROWID;
	CREATE INDEX IF NOT EXISTS by_thing ON items(thing, token);
	CREATE TABLE IF NOT EXISTS garbage (slot TEXT PRIMARY KEY, parts TEXT NOT NULL) WITHOUT ROWID;'

fn (h Host) file() string {
	return '.hashstack/secrets-' + h.scope + '.sqlite'
}

fn (h Host) session(g Grant) !&Journal {
	if os.real_path(h.root) != h.root || !os.is_dir(h.root) { return refusal(failed) }
	path := storage.private_sqlite_path(h.root, h.file()) or { return refusal(failed) }
	os.mkdir_all(os.dir(path), mode: 0o700) or { return refusal(failed) }
	guard := keystore.lock_migration(os.dir(path)) or { return refusal(failed) }
	mut ready := false
	defer { if !ready { guard.release() } }
	h.check(g)!
	mut db := storage.private_sqlite_writer(h.root, h.file()) or { return refusal(failed) }
	defer { if !ready { db.close() } }
	db.exec(schema) or { return refusal(failed) }
	db.limit_length(1024 * 1024) or { return refusal(failed) }
	session := &Journal{h, g, guard, db}
	session.recover()!
	ready = true
	return session
}

fn (s &Journal) close() {
	mut db := s.db
	db.close()
	s.guard.release()
}

fn (s &Journal) rows(query string, params []string, limit int) ![][]string {
	return s.db.query_limited(query, params, limit, 65536) or { return refusal(failed) }
}

fn (s &Journal) one(query string, params []string) ! {
	stmt := s.db.prepare(query) or { return refusal(failed) }
	defer { stmt.close() }
	stmt.insert_one(params, failed) or { return refusal(failed) }
}

fn (s &Journal) begin() ! {
	s.db.exec('BEGIN IMMEDIATE') or { return refusal(failed) }
}

fn (s &Journal) publish() ! {
	s.host.check(s.grant)!
	s.db.commit() or { return refusal(failed) }
}

fn (s &Journal) selection_row() ![]string {
	rows := s.rows('SELECT stage,active,fingerprint,other,second,cursor FROM selection WHERE id=1', [], 1)!
	if rows.len == 0 { return []string{} }
	return rows[0]
}

fn (s &Journal) selection() !Selection {
	row := s.selection_row()!
	if row.len == 0 || row[0] == 'new' { return refusal(key_missing) }
	if row[0] !in ['0', '1', '2', '3'] || (row[5] != '' && (row[0] != '3' || !digest(row[5]))) {
		return refusal(denied)
	}
	state := Selection{row[0].int(), Registration{row[1], row[2]}, Registration{row[3], row[4]}}
	return state.checked()!
}

fn (s &Journal) save(state Selection) ! {
	state.checked()!
	s.begin()!
	s.one("UPDATE selection SET stage=?,active=?,fingerprint=?,other=?,second=?,cursor='' WHERE id=1",
		[state.stage.str(), state.primary.vault, state.primary.fingerprint, state.other.vault,
			state.other.fingerprint])!
	s.publish()!
}

fn (s &Journal) abandoned(slot string, parts int) ! {
	s.one('INSERT INTO garbage(slot,parts) VALUES(?,?)', [slot, parts.str()])!
}

// A slot is queued before any native write. One transaction swaps the
// item pointer, removes the new slot from garbage and queues the old one.
// Repeating cleanup after any crash never consults a wrapping key.
fn (s &Journal) recover() ! {
	for {
		rows := s.rows('SELECT g.slot,g.parts,EXISTS(SELECT 1 FROM items WHERE slot=g.slot) FROM garbage g ORDER BY g.slot LIMIT 16', [], 16)!
		if rows.len == 0 { return }
		for row in rows {
			parts := row[1].int()
			if !contracts.vault_reclaim(parts, digest(row[0]) && row[1] == parts.str(), row[2] != '0') {
				return refusal(failed)
			}
			for part in 0 .. parts {
				s.host.backend.erase(row[0], part) or { return refusal(failed) }
			}
			s.begin()!
			s.one('DELETE FROM garbage WHERE slot=?', [row[0]])!
			s.publish()!
		}
	}
}
