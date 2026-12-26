module durable

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.sqlite
import json2

struct PiDocChange {
	name        string
	key         string
	id          i64
	revision    i64
	action      int
	version     int
	fingerprint string
	value       json2.Any
	ops         []json2.Any
}

fn (host &PiDocumentFile) stage(head PiDocHead, raw json2.Any, mut seen map[string]bool, mut budget PiDocBudget) !PiDocChange {
	if raw !is map[string]json2.Any { return error(pd_invalid) }
	row := raw.as_map()
	query_keys(row, ['name', 'key', 'id', 'revision', 'value', 'retire'])!
	if field(row, 'key') !is string || !jsonl_integer(row, 'id', 0) || !jsonl_integer(row, 'revision', 0)
		|| ('retire' in row && field(row, 'retire') !is bool) {
		return error(pd_invalid)
	}
	name := str_field(row, 'name')
	key := str_field(row, 'key')
	address := name + '\n' + key
	if address in seen { return error(pd_invalid) }
	seen[address] = true
	def := host.defs[name] or { return error(pd_invalid) }
	before := host.load(head, name, key, mut budget)!
	if !contracts.persistence_match(before.id, before.revision, field(row, 'id').i64(), field(row, 'revision').i64()) {
		return error(pd_conflict)
	}
	retire := 'retire' in row && field(row, 'retire').bool()
	value := field(row, 'value')
	has_value := 'value' in row
	mut period := host.checkpoint
	mut ops := []json2.Any{}
	if has_value {
		canonical := def.checked(value)!
		if canonical.len > 1048576 { return error(pd_invalid) }
		if before.id != 0 && !retire && before.depth < period {
			ops = chord.difference(before.value, value)
			if !before.fits(ops, canonical, mut budget) { period = 0 }
		}
	}
	action := contracts.persistence_action(before.revision, retire, has_value, before.depth, period)
	if action == 0 { return error(pd_invalid) }
	return PiDocChange{name, key, before.id, before.revision, action, def.version, def.fingerprint, value, ops}
}

fn (c PiDocChange) retire(db &sqlite.Connection) !json2.Any {
	pi_one(db, 'DELETE FROM chord_documents WHERE id=? AND revision=? AND retired_at IS NULL',
		[c.id.str(), c.revision.str()])!
	stmt := db.prepare('DELETE FROM chord_revisions WHERE document_id=?')!
	defer { stmt.close() }
	stmt.delete_rows([c.id.str()])!
	return {
		'kind':     json2.Any('document.retire')
		'id':       c.id
		'revision': c.revision
	}
}

fn (c PiDocChange) revision_row(db &sqlite.Connection, id i64, seq i64, kind string, content json2.Any) ! {
	pi_one(db, 'INSERT INTO chord_revisions(document_id,seq,kind,version,content) VALUES(?,?,?,?,?)',
		[id.str(), seq.str(), kind, c.version.str(), encode(content)])!
}

fn (c PiDocChange) base() map[string]json2.Any {
	return {
		'version':     json2.Any(c.version)
		'fingerprint': c.fingerprint
		'value':       c.value
	}
}

fn (c PiDocChange) create(db &sqlite.Connection, owner string, id i64, seq i64) !json2.Any {
	pi_one(db, "INSERT INTO chord_documents
		(id,owner,namespace,kind,key,history,created_at,revision,version,fingerprint)
		VALUES(?,?,'chord',?,?,'none',?,1,?,?)",
		[id.str(), owner, c.name, c.key, seq.str(), c.version.str(), c.fingerprint])!
	c.revision_row(db, id, seq, 'base', c.value)!
	mut record := {
		'id':          json2.Any(id)
		'owner':       owner
		'namespace':   'chord'
		'kind':        c.name
		'history':     'none'
		'createdAt':   seq
		'revision':    1
		'version':     c.version
		'fingerprint': c.fingerprint
	}
	if c.key != '' { record['key'] = c.key }
	return {
		'kind':   json2.Any('document.create')
		'record': record
		'base':   c.base()
	}
}

fn (c PiDocChange) update(db &sqlite.Connection, seq i64) !json2.Any {
	pi_one(db, 'UPDATE chord_documents SET revision=revision+1
		WHERE id=? AND revision=? AND version=? AND retired_at IS NULL',
		[c.id.str(), c.revision.str(), c.version.str()])!
	mut content := map[string]json2.Any{}
	if c.action == 5 {
		c.revision_row(db, c.id, seq, 'delta', c.ops)!
		content = {
			'kind':    json2.Any('delta')
			'version': c.version
			'ops':     c.ops
		}
	} else {
		c.revision_row(db, c.id, seq, 'base', c.value)!
		stmt := db.prepare('DELETE FROM chord_revisions WHERE document_id=? AND seq<?')!
		defer { stmt.close() }
		stmt.delete_rows([c.id.str(), seq.str()])!
		content = c.base()
		content['kind'] = 'base'
	}
	return {
		'kind':     json2.Any('document.change')
		'id':       c.id
		'revision': c.revision
		'content':  content
	}
}

// Pi orders retirements, creations and updates, retaining caller order in
// each group. The allocator, outbox and sequence advance in the same commit.
fn (host &PiDocumentFile) publish(head PiDocHead, seq i64, changes []PiDocChange) !i64 {
	db := host.db
	next := contracts.persistence_allocate(head.next, changes.filter(it.action in [3, 4]).len)
	if next == 0 { return error(pd_invalid) }
	mut writes := []json2.Any{}
	for c in changes {
		if c.action in [2, 4] { writes << c.retire(db)! }
	}
	mut id := head.next
	for c in changes {
		if c.action in [3, 4] {
			writes << c.create(db, host.owner, id, seq)!
			id++
		}
	}
	for c in changes {
		if c.action in [5, 6] { writes << c.update(db, seq)! }
	}
	if writes.len == 0 { return head.seq }
	if head.outbox {
		packet := encode(writes)
		if packet.len > 4194304 { return error(pd_invalid) }
		pi_one(db, 'INSERT INTO chord_outbox(seq,format,next_id,writes) VALUES(?,1,?,?)',
			[seq.str(), next.str(), packet])!
	}
	pi_one(db, 'UPDATE chord_meta SET last_seq=?,next_id=? WHERE singleton=1 AND last_seq=? AND next_id=?',
		[seq.str(), next.str(), head.seq.str(), head.next.str()])!
	return seq
}

pub fn (s PiDocuments) commit(expected i64, changes string) !i64 {
	raw := doc_json(changes)!
	if raw !is []json2.Any || raw.as_array().len !in 1 .. 129 { return error(pd_invalid) }
	mut host := s.file
	host.gate.lock()
	defer { host.gate.unlock() }
	head := host.begin(true)!
	mut saved := false
	defer { if !saved { host.rollback() } }
	seq := contracts.persistence_sequence(host.writable, head.seq, expected, raw.as_array().len)
	if seq == 0 { return error(pd_conflict) }
	mut edits := []PiDocChange{cap: raw.as_array().len}
	mut budget := PiDocBudget{}
	mut seen := map[string]bool{}
	for item in raw.as_array() {
		edits << host.stage(head, item, mut seen, mut budget)!
	}
	result := host.publish(head, seq, edits)!
	host.db.commit()!
	saved = true
	return result
}
