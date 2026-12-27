module durable

// Host-owned local SQLite session. See docs/vroom/sqlite.md.
import hashish.internal.sqlite
import hashish.internal.storage
import json2
import sync

@[noinit]
pub struct SqliteStore {
	owner &PiOwner
}

struct PiOwner {
	writer bool
	schema PiSchema
mut:
	gate   &sync.Mutex = sync.new_mutex()
	db     &sqlite.Connection
	memory &MemoryStorage
	closed bool
}

pub fn open_pi_sqlite(root string, name string, mode string, prefix string) !SqliteStore {
	schema := pi_schema(prefix)!
	mut db := storage.open_pi_file(root, name, mode)!
	mut opened := false
	defer { if !opened { db.close() } }
	writer := mode != 'read'
	db.exec(if writer { 'BEGIN IMMEDIATE' } else { 'BEGIN' })!
	// Rolling back also undoes all DDL. A failed validation must never
	// leave an older file partly upgraded.
	defer { if !opened { db.exec('ROLLBACK') or {} } }
	schema.check(db, mode == 'create', writer)!
	memory := schema.load(db)!
	db.commit()!
	opened = true
	return SqliteStore{ owner: &PiOwner{ writer: writer, schema: schema, db: db, memory: memory } }
}

fn (mut o PiOwner) stop() {
	if o.closed { return }
	o.closed = true
	o.memory.close()
	o.db.close()
}

pub fn (s SqliteStore) close() {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	o.stop()
}

pub fn (s SqliteStore) is_closed() bool {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	return o.closed
}

pub fn (s SqliteStore) status() !json2.Any {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.closed { return error(pi_invalid) }
	return {
		'readOnly':      json2.Any(!o.writer)
		'lastSequence':  o.memory.state.seq
		'schemaVersion': 3
	}
}

// Queries use a stable snapshot across pages. A refused refresh keeps it.
pub fn (s SqliteStore) refresh() !i64 {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.closed { return error(pi_invalid) }
	o.db.exec('BEGIN')!
	mut ok := false
	defer { if !ok { o.db.exec('ROLLBACK') or { o.stop() } } }
	o.schema.check(o.db, false, false)!
	mut snapshot := o.schema.load(o.db)!
	if snapshot.state.seq < o.memory.state.seq { return error(pi_invalid) }
	if snapshot.next_id < o.memory.next_id { snapshot.next_id = o.memory.next_id }
	o.db.commit()!
	ok = true
	o.memory = snapshot
	return snapshot.state.seq
}

pub fn (s SqliteStore) query(request map[string]json2.Any) !json2.Any {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.closed { return error(pi_invalid) }
	return o.memory.session_query(request, o.writer)!
}

pub fn (s SqliteStore) mint_id() !i64 {
	mut o := s.owner
	o.gate.lock()
	defer { o.gate.unlock() }
	if o.closed || !o.writer { return error(pi_invalid) }
	return o.memory.mint_id()!
}

fn (s SqliteStore) publish(request map[string]json2.Any, receive fn (int, i64)) !LiveCommit {
	mut o := s.owner
	result := o.write(request)!
	// Release both locks before the first callback. A callback can read
	// the new snapshot and even commit a successor.
	for index, seq in result.receipts { receive(index, seq) }
	return result
}

pub fn (s SqliteStore) commit(text string, receive fn (int, i64)) !LiveCommit {
	return s.publish(commit_request(text)!, receive)!
}

pub fn (s SqliteStore) exchange(text string) !json2.Any {
	return exchange_store(s, text)!
}
