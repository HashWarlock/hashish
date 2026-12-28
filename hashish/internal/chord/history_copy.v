module chord

import hashish.internal.contracts
import hashish.internal.storage { private_sqlite_writer }

// A logical copy contains immutable revisions and retry receipts only.
// Local delivery leases, indexes and checkpoint generations are never
// accepted as input. Rebuild heads and mint new generations on restore.
pub struct HistoryRevision {
pub:
	id          string
	revision    int
	request_id  string
	fingerprint string
	documents   [][]string
}

pub fn (view ReadView) copy_history(scope string, include fn (string) bool) ![]HistoryRevision {
	key(scope)!
	if !view.ready { return error('No workspace to back up') }
	// A broken history must not be silently repaired by discarding
	// versions without their receipts or heads without their versions.
	if view.db.query('SELECT 1 FROM pragma_foreign_key_check LIMIT 1', [])!.len != 0 {
		return error('Inconsistent Chord history')
	}
	// Avoid reading the bodies of any private object in the same scope.
	ids := view.db.query_limited('SELECT DISTINCT object_id FROM chord_commits
		WHERE scope=? ORDER BY object_id', [scope], 16384, 4194304)!
	mut items := []HistoryRevision{}
	mut used := 0
	mut rooms := 0
	for found in ids {
		id := found[0]
		if !include(id) { continue }
		key(id)!
		rooms++
		headers := view.db.query_limited('SELECT revision,request_id,fingerprint,writes,bytes
			FROM chord_commits WHERE scope=? AND object_id=? ORDER BY revision',
			[scope, id], 4096, 2097152)!
		if !contracts.backup_count(rooms, items.len + headers.len) { return error('Workspace limit exceeded') }
		for i, row in headers {
			request(row[1], row[2])!
			size := number(row[4])!
			writes := number(row[3])!
			if number(row[0])! != i + 1 || writes > 256 || size > 1048576
				|| !contracts.backup_budget(used, size) { return error('Invalid or oversized history') }
			used += size
			docs := view.db.query_limited('SELECT name,retired,body FROM chord_versions
				WHERE scope=? AND object_id=? AND revision=? ORDER BY name',
				[scope, id, row[0]], 256, 1048832)!
			item := HistoryRevision{id, i + 1, row[1], row[2], docs}
			_, bytes := item.checked_documents()!
			if docs.len != writes || bytes != size { return error('Incomplete Chord history') }
			items << item
		}
		// A missing or stale head cannot silently change which content a
		// reader sees after an otherwise valid history is reconstructed.
		invalid := view.db.query('SELECT 1 FROM
			(SELECT name,MAX(revision) AS last FROM chord_versions
				WHERE scope=? AND object_id=? GROUP BY name) v
			LEFT JOIN chord_heads h ON h.scope=? AND h.object_id=? AND h.name=v.name
			WHERE h.revision IS NULL OR h.revision<>v.last LIMIT 1', [scope,id,scope,id])!
		if invalid.len != 0 { return error('Inconsistent Chord heads') }
	}
	if !contracts.backup_count(rooms, items.len) { return error('No rooms to back up') }
	return items
}

fn (item HistoryRevision) checked_documents() !([]Document, int) {
	if item.documents.len !in 1 .. 257 { return error('Invalid history document count') }
	mut result := []Document{}
	mut size := 0
	mut previous := ''
	for row in item.documents {
		if row.len != 3 || row[0] <= previous { return error('Invalid history document order') }
		key(row[0])!
		previous = row[0]
		if row[1] == '0' {
			value := body(row[2])!
			json_budget(value, 0, 1048576 - size - row[0].len)!
		} else if row[1] != '1' || row[2] != '' {
			return error('Invalid history tombstone')
		}
		size += row[0].len + row[2].len
		if size > 1048576 { return error('History revision too large') }
		result << Document{row[0], row[1], row[2]}
	}
	return result, size
}

// Test freshness inside the writer transaction. A concurrent creator
// either wins before this check or observes the entire restored store.
pub fn restore_history(root string, scope string, items []HistoryRevision, guard fn (bool, bool) !) ! {
	key(scope)!
	if items.len !in 1 .. 4097 { return error('Invalid history size') }
	mut db := private_sqlite_writer(root, database)!
	defer { db.close() }
	db.exec(pragmas + 'PRAGMA synchronous = FULL; BEGIN IMMEDIATE;')!
	fresh := !initialized(db)!
	if !fresh { return error('Restore requires a new Vroom store') }
	db.exec(schema_v1)!
	mut previous := ''
	mut revision := 0
	mut used := 0
	for item in items {
		key(item.id)!
		request(item.request_id, item.fingerprint)!
		if item.id != previous {
			if item.id <= previous { return error('Unordered history') }
			previous = item.id
			revision = 0
		}
		revision++
		if item.revision != revision { return error('Non-contiguous history') }
		docs, size := item.checked_documents()!
		if !contracts.backup_budget(used, size) { return error('Oversized workspace') }
		used += size
		append_revision(db, scope, item.id, revision, item.request_id, item.fingerprint, docs, size)!
	}
	guard(used > 0 && revision > 0, fresh)!
	db.commit()!
}
