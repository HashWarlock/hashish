module roomsearch

import hashish.internal.chord
import hashish.internal.durable
import hashish.internal.model { field, str_field }
import hashish.internal.sqlite
import hashish.internal.storage
import json2
import rand

// FTS5 scores use corpus-wide statistics, even when a WHERE clause
// restricts the hits. Isolate each product's corpus and derive the file
// name from fixed-length hex so no product string becomes a path.
pub fn database(product string) string {
	return '.hashstack/roomsearch-' + model.sha(product)[7..] + '.sqlite'
}

// One copy of the text, in FTS5. Explicit writes avoid virtual-table
// triggers (which require SQLite to trust the schema). All three tables
// change within the same transaction as the corresponding scan cursor.
const schema_v1 = "
CREATE TABLE cursors (
  product TEXT NOT NULL, room TEXT NOT NULL, through INTEGER NOT NULL,
  tail TEXT NOT NULL, PRIMARY KEY(product,room),
  CHECK(through BETWEEN 1 AND 2147483647)
) WITHOUT ROWID;
CREATE TABLE messages (
  rowid INTEGER PRIMARY KEY, product TEXT NOT NULL, room TEXT NOT NULL,
  revision INTEGER NOT NULL, at TEXT NOT NULL,
  UNIQUE(product,room,revision),
  FOREIGN KEY(product,room) REFERENCES cursors(product,room)
    ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED
);
CREATE VIRTUAL TABLE message_search USING fts5(message, tokenize='unicode61');
PRAGMA application_id = 1213418835;
PRAGMA user_version = 1;"

fn initialize(db &sqlite.Connection) ! {
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	if version == [['1']] && app == [['1213418835']] { return }
	if version == [['0']] && app == [['0']] && db.query('SELECT 1 FROM sqlite_master LIMIT 1', [])!.len == 0 {
		db.exec(schema_v1)!
		return
	}
	return error('Unsupported Vroom search database')
}

// Called only for removed or restored rooms. The metadata rows cascade
// from the cursor. FTS5 has its own content table and needs explicit deletes.
fn forget(db &sqlite.Connection, product string, room string) ! {
	remove := db.prepare('DELETE FROM message_search WHERE rowid=?')!
	defer { remove.close() }
	// Keep memory bounded even when a long conversation disappears.
	mut after := '0'
	for {
		rows := db.query('SELECT rowid,revision FROM messages
			WHERE product=? AND room=? AND revision>? ORDER BY revision LIMIT 256',
			[product, room, after])!
		for row in rows {
			remove.insert_one([row[0]], 'Missing indexed Vroom text')!
			after = row[1]
		}
		if rows.len < 256 { break }
	}
	drop_cursor := db.prepare('DELETE FROM cursors WHERE product=? AND room=?')!
	defer { drop_cursor.close() }
	drop_cursor.insert_one([product, room], 'Missing Vroom search cursor')!
}

fn role(entry map[string]json2.Any) string {
	return match str_field(entry, 'action') {
		'message', 'generate' { 'user' }
		'reset' { if 'message' in entry { 'user' } else { '' } }
		'respond' { if 'message' in entry { 'assistant' } else { '' } }
		else { '' }
	}
}

// Watch local commits only. A fork's inherited transcript remains indexed
// in its original room, and resets do not erase older transcript entries.
fn scan(db &sqlite.Connection, view chord.ReadView, product string, room string, start int, head int,
	tail string) ! {
	metadata := db.prepare('INSERT INTO messages(product,room,revision,at) VALUES(?,?,?,?)')!
	defer { metadata.close() }
	text := db.prepare('INSERT INTO message_search(rowid,message) VALUES(last_insert_rowid(),?)')!
	defer { text.close() }
	mut through := start
	for through < head {
		limit := int_min(head - through, 100)
		page := durable.watch_in(view, product, room, through, limit)!
		if page.len == 0 { return error('Vroom changed during search') }
		for item in page {
			entry := item.as_map()
			through++
			if field(entry, 'revision').int() != through {
				return error('Unexpected Vroom search revision')
			}
			if role(entry) == '' { continue }
			message := str_field(entry, 'message')
			at := str_field(entry, 'at')
			if message.len !in 1 .. 4097 || at == '' {
				return error('Invalid committed Vroom message')
			}
			metadata.insert_one([product, room, through.str(), at], 'Missing Vroom search metadata')!
			text.insert_one([message], 'Missing Vroom search text')!
		}
	}
	save := db.prepare('INSERT INTO cursors(product,room,through,tail) VALUES(?,?,?,?)
		ON CONFLICT(product,room) DO UPDATE SET through=excluded.through,tail=excluded.tail')!
	defer { save.close() }
	save.insert_one([product, room, head.str(), tail], 'Missing Vroom search cursor')!
}

fn synchronize(db &sqlite.Connection, view chord.ReadView, product string, room string) !int {
	mut heads := map[string]int{}
	for item in durable.list_in(view, product)! {
		summary := item.as_map()
		id := str_field(summary, 'id')
		// Both search modes rank over the complete product, even on the
		// first history query. Restrict the returned hits in ranked().
		heads[id] = field(summary, 'revision').int()
	}
	mut starts := map[string]int{}
	mut tails := map[string]string{}
	for row in db.query('SELECT room,through,tail FROM cursors WHERE product=?', [product])! {
		id := row[0]
		n := row[1].int()
		if n <= 0 || n.str() != row[1] || n > heads[id] {
			forget(db, product, id)!
			continue
		}
		starts[id] = n
		tails[id] = row[2]
	}
	// A restored backup can regrow to an identical final entry on a
	// different branch. Only the original append marker allows reuse.
	checkpoints := view.checkpoints(product, starts)!
	mut changed := map[string]int{}
	for id, head in heads {
		if starts[id] != 0 && (id !in checkpoints || checkpoints[id] != tails[id]) {
			forget(db, product, id)!
			starts[id] = 0
		}
		if starts[id] < head { changed[id] = head }
	}
	markers := view.checkpoints(product, changed)!
	for id, head in changed {
		scan(db, view, product, id, starts[id], head, markers[id])!
	}
	return heads[room]
}

// Keep a 24-token SQLite excerpt, but center overlong product excerpts
// near the first match. Positions count Unicode code points, not bytes.
fn clip(marked string, marker string) string {
	text := if marker == '' { marked } else { marked.replace(marker, '') }
	points := text.runes()
	if points.len <= 300 { return text }
	if marker == '' { return points[..300].string() }
	first := marked.all_before(marker).runes().len
	if first < 49 || first >= points.len { return points[..300].string() }
	start := first - 48
	end := int_min(points.len, start + 299)
	return '…' + points[start..end].string()
}

const candidates = "SELECT m.room,m.revision,m.at,message_search.message,
	snippet(message_search,0,?1,'','…',24)
	FROM message_search JOIN messages m ON m.rowid=message_search.rowid
	WHERE message_search MATCH ?2 AND m.product=?3"

fn ranked(db &sqlite.Connection, product string, room string, query string, before int,
	limit int, marker string) ![][]string {
	expr := if room == '' { message_match(query) } else { history_match(query) }
	if expr == '' { return [][]string{} }
	if room == '' {
		return db.query(candidates + ' ORDER BY rank,m.at DESC,m.room,m.revision DESC LIMIT ?4',
			[marker, expr, product, (limit + 1).str()])!
	}
	return db.query(candidates + " AND m.room=?4 AND (?5='0' OR m.revision<?5)
		ORDER BY rank,m.revision DESC LIMIT ?6", [marker, expr, product, room, before.str(),
		(limit + 1).str()])!
}

// Recheck the whole ranked page against the same source snapshot as the scan.
fn project(view chord.ReadView, product string, rows [][]string, limit int, marker string) ![]json2.Any {
	mut names := map[string][]string{}
	for row in rows {
		if row[0] !in names { names[row[0]] = ['summary'] }
		names[row[0]] << 'entry-' + row[1]
	}
	mut documents := map[string]chord.Snapshot{}
	for id, keys in names {
		snapshot := view.select_docs(product, id, keys)!
		summary := field(snapshot.docs, 'summary').as_map()
		if str_field(summary, 'id') != id || str_field(summary, 'product') != product
			|| field(summary, 'revision').int() != snapshot.revision {
			return error('Vroom changed during search')
		}
		documents[id] = snapshot
	}
	mut hits := []json2.Any{}
	for row in rows {
		id := row[0]
		docs := documents[id].docs
		summary := field(docs, 'summary').as_map()
		entry := field(docs, 'entry-' + row[1]).as_map()
		speaker := role(entry)
		if speaker == '' || field(entry, 'revision').int().str() != row[1]
			|| str_field(entry, 'at') != row[2] || str_field(entry, 'message') != row[3] {
			return error('Vroom changed during search')
		}
		if hits.len == limit { break }
		hits << json2.Any({
			'id':       json2.Any(id)
			'title':    field(summary, 'title')
			'archived': field(summary, 'archived')
			'revision': field(entry, 'revision')
			'role':     json2.Any(speaker)
			'at':       field(entry, 'at')
			'snippet':  json2.Any(clip(row[4], marker))
		})
	}
	return hits
}

pub fn search(root string, product string, query string, room string, before int, limit int) !json2.Any {
	validate(query, room != '', before, limit)!
	mut db := storage.private_sqlite_writer(root, database(product))!
	defer { db.close() }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000; BEGIN IMMEDIATE;')!
	mut committed := false
	defer {
		if !committed { db.exec('ROLLBACK') or {} }
	}
	initialize(db)!
	mut view := chord.read_view(root)!
	defer { view.close() }
	through := synchronize(db, view, product, room)!
	marker := if room == '' { rand.uuid_v4() } else { '' }
	rows := ranked(db, product, room, query, before, limit, marker)!
	hits := project(view, product, rows, limit, marker) or {
		// Do not serve a mismatched excerpt. Force a rebuild of the
		// affected rooms on the next query instead of retaining bad cursors.
		mut invalid := map[string]bool{}
		for row in rows { invalid[row[0]] = true }
		for id, _ in invalid { forget(db, product, id)! }
		db.commit()!
		committed = true
		return err
	}
	db.commit()!
	committed = true
	if room != '' && through == 0 { return error('Unknown Vroom') }
	mut response := {
		'product': json2.Any(product)
		'hits':    json2.Any(hits)
		'more':    json2.Any(rows.len > limit)
	}
	if room != '' { response['indexedThrough'] = through }
	return response
}
