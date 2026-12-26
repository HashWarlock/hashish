module durable

// Pi Chord schema 4, from packages/chord/src/store/schema.ts (MIT, see
// docs/vroom/PI-LICENSE). The pinned comparison generates pi_documents.sql.
// Only a trusted host selects the private file, object type and contracts.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.sqlite
import hashish.internal.storage
import json2
import sync

const pd_invalid = 'Invalid Chord document request'
const pd_corrupt = 'Incompatible Chord document store'
const pd_conflict = 'Stale Chord document or sequence'
const pd_closed = 'Chord document store closed'

@[noinit]
pub struct PiDocuments {
	file &PiDocumentFile
}

struct PiDocumentFile {
	owner      string
	defs       map[string]DocDefinition
	checkpoint int
	writable   bool
	schema     string
mut:
	gate   &sync.Mutex = sync.new_mutex()
	db     &sqlite.Connection
	closed bool
}

struct PiDocHead {
	seq    i64
	next   i64
	outbox bool
}

pub fn open_pi_documents(root string, file string, mode string, owner string, declarations string, checkpoint int) !PiDocuments {
	if owner.len !in 1 .. 257 || owner.trim_space() == '' || !utf8.validate_str(owner)
		|| owner.bytes().any(it < 32 || it == 127) || checkpoint < 0 || checkpoint > 64 {
		return error(pd_invalid)
	}
	defs := doc_definitions(declarations)!
	for _, def in defs { if !def.persist { return error(pd_invalid) } }
	schema := $embed_file('@VMODROOT/hashish/internal/durable/pi_documents.sql').to_string().replace('\r\n', '\n')
	mut host := &PiDocumentFile{
		owner:      owner
		writable:   mode != 'read'
		schema:     schema
		defs:       defs
		checkpoint: checkpoint
		db:         storage.open_pi_file(root, file, mode)!
	}
	mut opened := false
	defer { if !opened { host.stop() } }
	if mode == 'create' {
		host.db.exec('BEGIN IMMEDIATE')!
		if host.db.query_limited('SELECT name FROM sqlite_schema LIMIT 1', [], 1, 256)!.len != 0 {
			return error(pd_corrupt)
		}
		host.db.exec(schema)!
		host.db.exec('INSERT INTO chord_store_schema VALUES(1,4); INSERT INTO chord_meta VALUES(1,0,2,1,0);')!
	} else {
		host.db.exec('BEGIN')!
	}
	host.head()!
	host.db.commit()!
	opened = true
	return PiDocuments{host}
}

fn (mut host PiDocumentFile) stop() {
	if host.closed { return }
	host.closed = true
	host.db.close()
}

pub fn (s PiDocuments) close() {
	mut host := s.file
	host.gate.lock()
	defer { host.gate.unlock() }
	host.stop()
}

// Check the complete SQL on the managed tables, including indexes and
// triggers, inside each transaction. Do not run SQL read from a file.
fn (host &PiDocumentFile) head() !PiDocHead {
	db := host.db
	if db.query_limited('PRAGMA encoding', [], 1, 16)! != [['UTF-8']] { return error(pd_corrupt) }
	ddl := db.query_limited("SELECT sql FROM sqlite_schema WHERE sql IS NOT NULL
		AND tbl_name COLLATE NOCASE IN ('chord_store_schema','chord_meta','chord_tables',
		'chord_documents','chord_revisions','chord_outbox') ORDER BY type DESC,name", [], 11, 16384)!
	if ddl.len != 11 || ddl.map(it[0].replace('\r\n', '\n') + ';\n').join('') != host.schema {
		return error(pd_corrupt)
	}
	if db.query_limited('SELECT singleton,version FROM chord_store_schema', [], 1, 32)! != [[
		'1',
		'4',
	]] {
		return error(pd_corrupt)
	}
	rows := db.query_limited('SELECT singleton,last_seq,next_id,outbox,outbox_floor,
		coalesce((SELECT max(id) FROM chord_documents),0),
		coalesce((SELECT max(seq) FROM chord_outbox),0) FROM chord_meta', [], 1, 160)!
	if rows.len != 1 || rows[0][0] != '1' || rows[0][3] !in ['0', '1'] { return error(pd_corrupt) }
	r := rows[0]
	seq := pi_number(r[1])!
	next := pi_number(r[2])!
	outbox := r[3] == '1'
	if !contracts.persistence_head(seq, next, pi_number(r[5])!, outbox, pi_number(r[4])!, pi_number(r[6])!) {
		return error(pd_corrupt)
	}
	return PiDocHead{seq, next, outbox}
}

fn (mut host PiDocumentFile) rollback() {
	host.db.exec('ROLLBACK') or { host.stop() }
}

fn (mut host PiDocumentFile) begin(write bool) !PiDocHead {
	if host.closed { return error(pd_closed) }
	if write && !host.writable { return error(pd_invalid) }
	host.db.exec(if write { 'BEGIN IMMEDIATE' } else { 'BEGIN' })!
	return host.head() or {
		host.rollback()
		return err
	}
}

pub fn (s PiDocuments) sequence() !i64 {
	mut host := s.file
	host.gate.lock()
	defer { host.gate.unlock() }
	head := host.begin(false)!
	defer { host.rollback() }
	return head.seq
}

fn pd_key(def DocDefinition, key string) ! {
	if (!def.keyed && key != '') || key.len > 1024 || !utf8.validate_str(key) || key.contains('\x00') {
		return error(pd_invalid)
	}
}

// Read one current snapshot in SQLite BINARY order, the UTF-8 code point
// order used by Pi. A missing cursor includes the empty singleton key.
pub fn (s PiDocuments) keys(name string, after ?string, limit int) ![]string {
	mut host := s.file
	host.gate.lock()
	defer { host.gate.unlock() }
	def := host.defs[name] or { return error(pd_invalid) }
	if limit !in 1 .. 257 { return error(pd_invalid) }
	cursor := after or { '' }
	pd_key(def, cursor)!
	host.begin(false)!
	defer { host.rollback() }
	rows := host.db.query_limited("SELECT key,host IS NULL FROM chord_documents
		WHERE owner=? AND namespace='chord' AND kind=? AND retired_at IS NULL
		AND (?='0' OR key>?) ORDER BY key LIMIT ?",
		[host.owner, name, if after == none { '0' } else { '1' }, cursor, limit.str()], limit, 263000)!
	mut keys := []string{cap: rows.len}
	for row in rows {
		if row[1] != '1' { return error(pd_corrupt) }
		pd_key(def, row[0])!
		keys << row[0]
	}
	return keys
}

pub fn (s PiDocuments) get(name string, key string) !json2.Any {
	mut host := s.file
	host.gate.lock()
	defer { host.gate.unlock() }
	head := host.begin(false)!
	defer { host.rollback() }
	mut budget := PiDocBudget{}
	row := host.load(head, name, key, mut budget)!
	if row.id == 0 { return json2.Any(json2.null) }
	return {
		'value':  row.value
		'stored': json2.Any({
			'id':              json2.Any(row.id)
			'version':         row.version
			'revision':        row.revision
			'deltasSinceBase': row.depth
		})
	}
}
