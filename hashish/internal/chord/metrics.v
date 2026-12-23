module chord

import hashish.internal.contracts
import hashish.internal.storage { private_sqlite_path }
import json2
import os

fn store_counts(objects i64, commits i64, versions i64, stored i64, live i64, size i64, retired i64) !json2.Any {
	if !contracts.chord_counts(objects, commits, versions, stored, live, size, retired) {
		return error('Inconsistent Chord counters')
	}
	return {
		'objects':          json2.Any(objects)
		'commits':          json2.Any(commits)
		'versions':         json2.Any(versions)
		'storedBytes':      json2.Any(stored)
		'liveDocuments':    json2.Any(live)
		'liveBytes':        json2.Any(size)
		'retiredDocuments': json2.Any(retired)
	}
}

// These are scoped logical counts, never the size of a shared database.
// A byte is one UTF-8 byte of the document name or encoded JSON body.
// Tombstones retain their name, and only count toward storedBytes.
pub fn metrics(root string, scope string) !json2.Any {
	key(scope)!
	path := private_sqlite_path(root, database)!
	if !os.exists(path) { return store_counts(0, 0, 0, 0, 0, 0, 0)! }
	mut db, exists := reader(root)!
	defer { db.close() }
	if !exists { return store_counts(0, 0, 0, 0, 0, 0, 0)! }
	history := db.query('SELECT COUNT(DISTINCT object_id),COUNT(*),
		COALESCE(SUM(writes),0),COALESCE(SUM(bytes),0)
		FROM chord_commits WHERE scope=?', [scope])![0]
	heads := db.query('SELECT COUNT(*)-COALESCE(SUM(v.retired),0),
		COALESCE(SUM(CASE WHEN v.retired=0 THEN
			length(CAST(v.name AS BLOB))+length(CAST(v.body AS BLOB)) ELSE 0 END),0),
		COALESCE(SUM(v.retired),0),COUNT(*)-COUNT(v.revision)
		FROM chord_heads h LEFT JOIN chord_versions v USING(scope,object_id,revision,name)
		WHERE h.scope=?', [scope])![0]
	if heads[3] != '0' { return error('Missing Chord heads') }
	return store_counts(history[0].i64(), history[1].i64(), history[2].i64(), history[3].i64(),
		heads[0].i64(), heads[1].i64(), heads[2].i64())!
}
