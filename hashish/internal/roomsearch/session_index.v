module roomsearch

// Pi apps/roam/plugins/search/database.ts. See docs/vroom/PI-LICENSE.
// Private Durable transcripts and the product CLI have different grants,
// identifier spaces and retention rules. Do not share their FTS corpus.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.sqlite
import hashish.internal.storage
import rand

const search_error = 'Vroom session search unavailable'
const history_schema = "
CREATE TABLE identity (product TEXT PRIMARY KEY, instance TEXT NOT NULL);
CREATE TABLE deleted_sessions (session TEXT PRIMARY KEY);
CREATE TABLE cursors (session TEXT NOT NULL, room INTEGER NOT NULL,
  through INTEGER NOT NULL CHECK (through BETWEEN 0 AND 9007199254740991),
  marker TEXT NOT NULL, generation TEXT NOT NULL, PRIMARY KEY(session,room));
CREATE TABLE messages (rowid INTEGER PRIMARY KEY, session TEXT NOT NULL,
  room INTEGER NOT NULL, entry INTEGER NOT NULL, role TEXT NOT NULL CHECK(role IN ('user','assistant')),
  at INTEGER NOT NULL, ticket TEXT NOT NULL, UNIQUE(session,entry));
CREATE INDEX by_conversation ON messages(session,room,entry);
CREATE VIRTUAL TABLE message_search USING fts5(message, tokenize='unicode61');
PRAGMA application_id=1213418836;
PRAGMA user_version=1;"

// Optional on older indexes. Only startup can add the auxiliary table.
// Commitments contain no message text. Each belongs to one product DB.
const prefix_table = 'CREATE TABLE IF NOT EXISTS history_prefixes (
	session TEXT NOT NULL, room INTEGER NOT NULL, through INTEGER NOT NULL,
	marker TEXT NOT NULL, PRIMARY KEY(session,room,through)) WITHOUT ROWID'

struct HistoryIndex {
	prefixes bool
	root     string
	product  string
	instance string
	opening  string
}

fn history_file(product string) string {
	return '.hashstack/history-' + model.sha(product)[7..] + '.sqlite'
}

fn write_row(db &sqlite.Connection, statement string, args []string) ! {
	stmt := db.prepare(statement)!
	defer { stmt.close() }
	stmt.insert_one(args, search_error)!
}

fn delete_rows(db &sqlite.Connection, statement string, args []string) ! {
	stmt := db.prepare(statement)!
	defer { stmt.close() }
	stmt.delete_rows(args)!
}

// A lost schema stamp is recoverable only for our own exact schema.
// Compare all objects (including triggers and FTS shadow tables) against
// an empty reference database from this SQLite build. Keep tombstones.
// The caller owns one immediate transaction covering every check and write.
fn (index HistoryIndex) rebuild_unstamped(db &sqlite.Connection) ! {
	mut expected := storage.connect_sqlite(':memory:', storage.sqlite_read_write_create)!
	defer { expected.close() }
	expected.exec(history_schema)!
	if db.query("SELECT 1 FROM sqlite_master WHERE name='history_prefixes'", [])!.len > 0 {
		expected.exec(prefix_table)!
	}
	objects := "SELECT type,name,tbl_name,coalesce(sql,'') FROM sqlite_master ORDER BY name,type"
	if db.query(objects, [])! != expected.query(objects, [])! { return error(search_error) }
	index.identity(db)!
	db.exec('DELETE FROM message_search; DELETE FROM messages; DELETE FROM cursors;')!
	db.exec(prefix_table)!
	db.exec('DELETE FROM history_prefixes; PRAGMA user_version=1;')!
	write_row(db, 'UPDATE identity SET instance=? WHERE product=?', [rand.uuid_v4(), index.product])!
}

// Only an explicit startup may provision an empty file. Never open a
// running index with CREATE, even if it disappears between path and open.
fn (index HistoryIndex) connect(startup bool, write bool) !&sqlite.Connection {
	file := history_file(index.product)
	mut db := if startup {
		storage.private_sqlite_writer(index.root, file)!
	} else if write {
		storage.connect_sqlite(storage.private_sqlite_path(index.root, file)!, storage.sqlite_read_write)!
	} else {
		storage.private_sqlite_reader(index.root, file)!
	}
	mut ok := false
	defer { if !ok { db.close() } }
	db.exec('PRAGMA trusted_schema=OFF; PRAGMA busy_timeout=5000;')!
	if write { db.exec('BEGIN IMMEDIATE')! } else { db.exec('BEGIN')! }
	version := db.query('PRAGMA user_version', [])!
	app := db.query('PRAGMA application_id', [])!
	empty := version == [['0']] && app == [['0']] && db.query('SELECT 1 FROM sqlite_master LIMIT 1', [])!.len == 0
	if startup && write && app == [['1213418836']] && version == [['0']] {
		index.rebuild_unstamped(db)!
	}
	compatible := app == [['1213418836']] && db.query('PRAGMA user_version', [])! == [['1']]
	if !contracts.history_open(startup, empty, compatible) { return error(search_error) }
	if empty {
		db.exec(history_schema)!
		write_row(db, 'INSERT INTO identity VALUES (?,?)', [index.product, rand.uuid_v4()])!
	}
	if index.instance != '' && index.identity(db)! != index.instance { return error(search_error) }
	ok = true
	return db
}

fn (index HistoryIndex) identity(db &sqlite.Connection) !string {
	rows := db.query('SELECT product,instance FROM identity LIMIT 2', [])!
	if rows.len != 1 || rows[0][0] != index.product || !model.valid_uuid(rows[0][1]) {
		return error(search_error)
	}
	return rows[0][1]
}

fn new_index(root string, product string, startup bool) !HistoryIndex {
	index := HistoryIndex{false, root, product, '', ''}
	mut db := index.connect(startup, true)!
	defer { db.close() }
	instance := index.identity(db)!
	db.query('SELECT session,room,through,marker,generation FROM cursors LIMIT 0', [])!
	db.query('SELECT session FROM deleted_sessions LIMIT 0', [])!
	db.query("SELECT m.session,m.room,m.entry,m.role,m.at,m.ticket,f.message
		FROM message_search f JOIN messages m ON f.rowid=m.rowid WHERE message_search MATCH 'probe' LIMIT 0", [])!
	if startup { db.exec(prefix_table)! }
	prefixes := db.query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='history_prefixes'", [])!.len == 1
	if prefixes {
		db.query('SELECT session,room,through,marker FROM history_prefixes LIMIT 0', [])!
	}
	db.commit()!
	return HistoryIndex{prefixes, root, product, instance, rand.uuid_v4()}
}

struct HistoryKey {
	session string
	room    i64
}

struct Bookmark {
	through    i64
	marker     string
	generation string
	opening    string
	removed    bool
}

fn (index HistoryIndex) bookmark(db &sqlite.Connection, key HistoryKey) !Bookmark {
	rows := db.query('SELECT through,marker,generation FROM cursors WHERE session=? AND room=?',
		[key.session, key.room.str()])!
	if db.query('SELECT 1 FROM deleted_sessions WHERE session=?', [key.session])!.len > 0 {
		return Bookmark{ removed: true }
	}
	if rows.len == 0 { return Bookmark{ generation: index.instance, opening: index.opening } }
	row := rows[0]
	if row[0] != row[0].i64().str() || row[0].i64() < 0 || row[0].i64() > 9007199254740991
		|| !model.valid_uuid(row[2]) || (row[0] != '0' && !model.valid_digest(row[1])) {
		return error(search_error)
	}
	return Bookmark{row[0].i64(), row[1], row[2], index.opening, false}
}

fn (index HistoryIndex) lookup(key HistoryKey) !Bookmark {
	mut db := index.connect(false, false)!
	defer { db.close() }
	return index.bookmark(db, key)!
}

fn save_bookmark(db &sqlite.Connection, key HistoryKey, next Bookmark) ! {
	write_row(db, 'INSERT INTO cursors VALUES (?,?,?,?,?) ON CONFLICT(session,room) DO UPDATE SET
		through=excluded.through, marker=excluded.marker, generation=excluded.generation',
		[key.session, key.room.str(), next.through.str(), next.marker, next.generation])!
}

struct HistoryBatch {
	held     Bookmark
	through  i64
	marker   string
	messages []Spoken
}

fn (index HistoryIndex) publish(key HistoryKey, batch HistoryBatch) !Bookmark {
	mut db := index.connect(false, true)!
	defer { db.close() }
	current := index.bookmark(db, key)!
	next := contracts.history_advance(current.through, batch.held.through, batch.through,
		batch.held.generation == current.generation && batch.held.opening == current.opening, current.removed)
	if next < 0 { return Bookmark{ removed: true } }
	for item in batch.messages {
		if !contracts.history_entry(batch.held.through, batch.through, item.entry) {
			return error(search_error)
		}
	}
	if next == current.through { return current }
	if !model.valid_digest(batch.marker) { return error(search_error) }
	meta := db.prepare('INSERT INTO messages(session,room,entry,role,at,ticket) VALUES (?,?,?,?,?,?)')!
	defer { meta.close() }
	text := db.prepare('INSERT INTO message_search(rowid,message) VALUES (last_insert_rowid(),?)')!
	defer { text.close() }
	for item in batch.messages {
		if !contracts.history_entry(current.through, next, item.entry) { continue }
		meta.insert_one([key.session, key.room.str(), item.entry.str(), item.role, item.at.str(),
			rand.uuid_v4()], search_error)!
		text.insert_one([item.text], search_error)!
	}
	saved := Bookmark{next, batch.marker, current.generation, index.opening, false}
	if index.prefixes && current.through > 0 {
		write_row(db, 'INSERT OR REPLACE INTO history_prefixes(session,room,through,marker) VALUES (?,?,?,?)',
			[key.session, key.room.str(), current.through.str(), current.marker])!
	}
	save_bookmark(db, key, saved)!
	db.commit()!
	return saved
}

// The digest covers all local records, including non-indexed content.
// Same-length replacements, absent checkpoints and legacy indexes all
// require a rebuild. Trim rechecks the held cursor under the write lock.
fn (index HistoryIndex) surviving(key HistoryKey, held Bookmark, tail i64, marker string) !i64 {
	if !index.prefixes || tail <= 0 || tail >= held.through || !model.valid_digest(marker) {
		return 0
	}
	mut db := index.connect(false, false)!
	defer { db.close() }
	rows := db.query('SELECT marker FROM history_prefixes WHERE session=? AND room=? AND through=?',
		[key.session, key.room.str(), tail.str()])!
	return contracts.search_repair_cut(held.through, tail, rows.len == 1 && rows[0][0] == marker)
}

// A missing prefix invalidates its entire suffix. A second writer may have
// advanced or repaired the cursor while the reader compared the source.
fn (index HistoryIndex) trim(key HistoryKey, held Bookmark, cut i64, marker string) !Bookmark {
	mut db := index.connect(false, true)!
	defer { db.close() }
	current := index.bookmark(db, key)!
	if !contracts.history_repair(held.through, current.through, cut, held.generation == current.generation && held.opening == current.opening && held.marker == current.marker,
		current.removed) {
		return Bookmark{ removed: true }
	}
	args := [key.session, key.room.str(), cut.str()]
	delete_rows(db, 'DELETE FROM message_search WHERE rowid IN (SELECT rowid FROM messages WHERE session=? AND room=? AND entry>?)', args)!
	delete_rows(db, 'DELETE FROM messages WHERE session=? AND room=? AND entry>?', args)!
	if index.prefixes {
		delete_rows(db, 'DELETE FROM history_prefixes WHERE session=? AND room=? AND through>=?', args)!
	}
	next := Bookmark{cut, marker, rand.uuid_v4(), index.opening, false}
	save_bookmark(db, key, next)!
	db.commit()!
	return next
}

fn (index HistoryIndex) remove(session string) ! {
	mut db := index.connect(false, true)!
	defer { db.close() }
	delete_rows(db, 'DELETE FROM message_search WHERE rowid IN (SELECT rowid FROM messages WHERE session=?)', [session])!
	delete_rows(db, 'DELETE FROM messages WHERE session=?', [session])!
	delete_rows(db, 'DELETE FROM cursors WHERE session=?', [session])!
	if index.prefixes {
		delete_rows(db, 'DELETE FROM history_prefixes WHERE session=?', [session])!
	}
	delete_rows(db, 'INSERT OR IGNORE INTO deleted_sessions VALUES (?)', [session])!
	db.commit()!
}
