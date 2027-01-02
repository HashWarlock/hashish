module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.storage
import json2

struct SessionFolder {
	folder string
	at     i64
}

// SQLite BINARY and Chord compare valid UTF-8 by code point. Canonical
// JSON keys use UTF-16, which would invert some supplementary characters.
fn folder_order(a string, b string) int {
	if a == b { return 0 }
	return if a < b { -1 } else { 1 }
}

fn (s &DeploymentState) person_bucket(person string, machine string) string {
	return model.sha([s.scope, 'folders', person, machine].join('\x00'))
}

fn (s &DeploymentState) read_folders(db ProfileQuery, bucket string) ![]SessionFolder {
	rows := db.query_limited('SELECT folders,checksum FROM session_history WHERE bucket=?', [bucket], 1, 65536)!
	if rows.len == 0 { return []SessionFolder{} }
	row := rows[0]
	if row.len != 2 || row[1] != work_digest(s.scope, bucket, row[0]) {
		return error(owner_unavailable)
	}
	list := json2.decode[[]SessionFolder](row[0], strict: true) or { return error(owner_unavailable) }
	if list.len !in 1 .. 6 || json2.encode(list) != row[0] { return error(owner_unavailable) }
	for i, item in list {
		if !session_folder_valid(item.folder) || !work_clock(item.at) || list[..i].any(it.folder == item.folder) {
			return error(owner_unavailable)
		}
		if i > 0 && !contracts.session_folder_precedes(list[i - 1].at, item.at, folder_order(list[i - 1].folder, item.folder)) {
			return error(owner_unavailable)
		}
	}
	return list
}

fn (s &DeploymentState) folder_changes(db ProfileQuery, person string, machine string, folder string, at i64) ![]SessionChange {
	bucket := s.person_bucket(person, machine)
	list := s.read_folders(db, bucket)!
	mut keep := []SessionFolder{cap: 6}
	mut last := i64(-1)
	mut rank := 0
	for entry in list {
		if entry.folder == folder {
			last = entry.at
			continue
		}
		if contracts.session_folder_precedes(entry.at, at, folder_order(entry.folder, folder)) {
			rank++
		}
		keep << entry
	}
	if !contracts.session_remember_folder(profile_label(person), profile_label(machine), at, last, rank) {
		return []SessionChange{}
	}
	keep.insert(rank, SessionFolder{folder, at})
	if keep.len > 5 { keep.trim(5) }
	raw := json2.encode(keep)
	return [SessionChange{'INSERT OR REPLACE INTO session_history(bucket,folders,checksum) VALUES(?,?,?)', [
		bucket,
		raw,
		work_digest(s.scope, bucket, raw),
	], false}]
}

pub fn (h PluginDeployment) recent_folders(person string, machine string) ![]string {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if !profile_label(person) || !profile_label(machine) { return error(owner_invalid) }
	mut db := storage.private_sqlite_reader(s.root, deployment_file)!
	defer { db.close() }
	db.exec('BEGIN;')!
	s.work_authority(db)!
	list := s.read_folders(db, s.person_bucket(person, machine))!
	if !s.granted() { return error(owner_forbidden) }
	return list.map(it.folder)
}
