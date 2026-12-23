module chord

import hashish.internal.contracts
import hashish.internal.sqlite
import hashish.internal.storage { private_sqlite_path }
import json2
import os

pub fn read(root string, scope string, id string) !Snapshot {
	return snapshot(root, scope, id, -1, [])
}

// Load a subset at a single snapshot. An absent name is distinct from a
// present null-valued document. No reads create the database.
pub fn select_docs(root string, scope string, id string, names []string) !Snapshot {
	return subset(root, scope, id, -1, names)
}

pub fn select_at(root string, scope string, id string, revision int, names []string) !Snapshot {
	if revision < 0 { return error('Invalid Chord revision') }
	return subset(root, scope, id, revision, names)
}

fn subset(root string, scope string, id string, point int, names []string) !Snapshot {
	if names.len !in 1 .. 257 { return error('Expected 1 to 256 document names') }
	for name in names { key(name)! }
	return snapshot(root, scope, id, point, names)
}

// Revision zero is the initial empty object. Never silently substitute the
// latest snapshot for a requested future revision.
pub fn at(root string, scope string, id string, revision int) !Snapshot {
	if revision < 0 { return error('Invalid Chord revision') }
	return snapshot(root, scope, id, revision, [])
}

fn empty(id string, revision int) !Snapshot {
	if revision > 0 { return error('Unknown Chord revision') }
	return Snapshot{ id: id }
}

fn snapshot(root string, scope string, id string, point int, names []string) !Snapshot {
	address(scope, id)!
	path := private_sqlite_path(root, database)!
	if !os.exists(path) || point == 0 { return empty(id, point) }
	mut db, exists := reader(root)!
	defer { db.close() }
	if !exists { return empty(id, point) }
	return snapshot_in(db, scope, id, point, names)
}

pub fn (view ReadView) select_docs(scope string, id string, names []string) !Snapshot {
	address(scope, id)!
	if names.len !in 1 .. 257 { return error('Expected 1 to 256 document names') }
	for name in names { key(name)! }
	if !view.ready { return empty(id, -1) }
	return snapshot_in(view.db, scope, id, -1, names)
}

fn snapshot_in(db &sqlite.Connection, scope string, id string, point int, names []string) !Snapshot {
	head := latest(db, scope, id)!
	if point > head { return error('Unknown Chord revision') }
	mut args := [scope, id]
	mut filters := ''
	if names.len > 0 {
		// Only placeholder count is generated. Names are always bound.
		filters = ' AND name IN (?' + ',?'.repeat(names.len - 1) + ')'
		args << names
	}
	mut heads := 'SELECT scope,object_id,name,revision FROM chord_heads
		WHERE scope=? AND object_id=?' + filters
	if point > 0 && point != head {
		heads = 'SELECT scope,object_id,name,MAX(revision) AS revision FROM chord_versions
			WHERE scope=? AND object_id=?' + filters + ' AND revision<=? GROUP BY scope,object_id,name'
		args << point.str()
	}
	// A dangling head must fail the entire read. SQLite returns NULL for
	// the missing row and the connection adapter rejects unexpected NULLs.
	sql := 'SELECT h.name,v.body FROM (' + heads + ') h LEFT JOIN chord_versions v
		USING(scope,object_id,revision,name) WHERE v.retired=0 OR v.retired IS NULL'
	mut docs := map[string]json2.Any{}
	for row in db.query(sql + ' ORDER BY h.name', args)! {
		key(row[0])!
		docs[row[0]] = body(row[1])!
	}
	return Snapshot{id, if point < 0 { head } else { point }, docs}
}

// A list projects only the requested live document from each object, but
// the revision is that of the entire object, including later unrelated edits.
pub fn list(root string, scope string, doc string) ![]Snapshot {
	mut view := read_view(root)!
	defer { view.close() }
	return view.list(scope, doc)
}

pub fn (view ReadView) list(scope string, doc string) ![]Snapshot {
	key(scope)!
	key(doc)!
	mut result := []Snapshot{}
	if !view.ready { return result }
	for row in view.db.query('SELECT h.object_id,
		(SELECT MAX(revision) FROM chord_commits c WHERE c.scope=h.scope AND c.object_id=h.object_id),
		v.body FROM chord_heads h LEFT JOIN chord_versions v USING(scope,object_id,revision,name)
		WHERE h.scope=? AND h.name=? AND (v.retired=0 OR v.retired IS NULL) ORDER BY h.object_id', [scope, doc])! {
		key(row[0])!
		result << Snapshot{row[0], number(row[1])!, {doc: body(row[2])!}}
	}
	return result
}

fn page(db &sqlite.Connection, scope string, id string, since int, head int, limit int) ![]Change {
	if !contracts.chord_watch(since, head, limit) { return error('Invalid Chord watch cursor or limit') }
	mut sizes := []int{}
	mut counts := []int{}
	mut used := 0
	for row in db.query('SELECT revision,writes,bytes FROM chord_commits
		WHERE scope=? AND object_id=? AND revision>? ORDER BY revision LIMIT ?',
		[scope, id, since.str(), limit.str()])! {
		revision, writes, size := number(row[0])!, number(row[1])!, number(row[2])!
		if revision != since + sizes.len + 1 || writes > 256 || size > 1048576 {
			return error('Invalid Chord commit history')
		}
		if !contracts.chord_page(used, size) { break }
		used += size
		counts << writes
		sizes << size
	}
	mut changes := []Change{cap: sizes.len}
	if sizes.len == 0 {
		if since != head { return error('Missing Chord commit') }
		return changes
	}
	rows := db.query('SELECT revision,name,retired,body FROM chord_versions
		WHERE scope=? AND object_id=? AND revision>? AND revision<=? ORDER BY revision,name',
		[scope,id,since.str(),(since + sizes.len).str()])!
	mut position := 0
	for i, count in counts {
		revision := since + i + 1
		mut put := map[string]json2.Any{}
		mut remove := []string{}
		mut bytes := 0
		for _ in 0 .. count {
			if position >= rows.len { return error('Incomplete Chord commit') }
			row := rows[position]
			if number(row[0])! != revision { return error('Incorrect Chord sequence') }
			key(row[1])!
			match row[2] {
				'0' { put[row[1]] = body(row[3])! }
				'1' {
					if row[3] != '' { return error('Invalid retired document') }
					remove << row[1]
				}
				else { return error('Unknown Chord edit') }
			}
			bytes += row[1].len + row[3].len
			position++
		}
		if bytes != sizes[i] { return error('Incorrect Chord commit size') }
		changes << Change{revision, put, remove}
	}
	if position != rows.len { return error('Unexpected Chord edits') }
	return changes
}

// Return a bounded, whole-commit page. Continue from the final revision
// until an empty page. Retired documents appear only in remove.
pub fn watch(root string, scope string, id string, since int, limit int) ![]Change {
	mut view := read_view(root)!
	defer { view.close() }
	return view.watch(scope, id, since, limit)
}

pub fn (view ReadView) watch(scope string, id string, since int, limit int) ![]Change {
	address(scope, id)!
	if view.ready {
		return page(view.db, scope, id, since, latest(view.db, scope, id)!, limit)
	}
	if !contracts.chord_watch(since, 0, limit) { return error('Invalid Chord watch cursor or limit') }
	return []Change{}
}
