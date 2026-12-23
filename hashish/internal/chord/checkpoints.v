module chord

import hashish.internal.model { sorted_keys }
import hashish.internal.sqlite
import hashish.internal.storage { private_sqlite_path }
import os

// A projection can read many pages, objects and receipts. Hold one
// transaction for that operation so concurrent appends cannot splice two
// histories into a single indexed snapshot. Missing stores remain empty.
pub struct ReadView {
mut:
	db    &sqlite.Connection = &sqlite.Connection{}
	ready bool
}

pub fn read_view(root string) !ReadView {
	if !os.exists(private_sqlite_path(root, database)!) { return ReadView{} }
	db, ready := reader(root)!
	return ReadView{db, ready}
}

pub fn (mut view ReadView) close() {
	view.ready = false
	view.db.close()
}

fn has_generations(db &sqlite.Connection) !bool {
	rows := db.query("SELECT 1 FROM pragma_table_info('chord_commits') WHERE name='generation'", [])!
	return rows.len == 1
}

// A generation identifies the actual append, even if an older backup is
// restored and the final request is replayed byte for byte. These are
// local cache markers, never credentials or externally visible receipts.
// An absent marker requires replay from zero.
pub fn (view ReadView) checkpoints(scope string, cursors map[string]int) !map[string]string {
	key(scope)!
	mut result := map[string]string{}
	for id, revision in cursors {
		key(id)!
		if revision < 1 { return error('Invalid Chord checkpoint revision') }
	}
	if cursors.len == 0 || !view.ready || !has_generations(view.db)! { return result }
	ids := sorted_keys(cursors.keys())
	for i := 0; i < ids.len; i += 128 {
		group_ids := ids[i..int_min(ids.len, i + 128)]
		mut args := []string{cap: 2 * group_ids.len + 1}
		for id in group_ids { args << [id, cursors[id].str()] }
		args << scope
		sql := 'WITH requested(id,rev) AS (VALUES (?,?)' + ',(?,?)'.repeat(group_ids.len - 1)
			+ ') SELECT c.object_id,c.generation FROM requested r JOIN chord_commits c
				ON c.object_id=r.id AND c.revision=r.rev WHERE c.scope=?'
		for row in view.db.query(sql, args)! {
			if row[1].len == 32 && row[1].bytes().all(it.is_hex_digit()) {
				result[row[0]] = row[1]
			}
		}
	}
	return result
}
