module durable

// Pi Durable storage/sqlite/commit.ts. See docs/vroom/PI-LICENSE.
// A logical refusal ends the accepted prefix. A SQL error anywhere,
// including on the final metadata update, aborts the whole transaction.
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import hashish.internal.sqlite
import json2

struct PiInsert {
	statement string
	args      []string
}

struct PiChanges {
mut:
	rows  []PiInsert
	clear []string
}

fn (mut changes PiChanges) add(prefix string, kind string, row map[string]json2.Any, seq i64) ! {
	for table in pi_tables {
		if table.kind != kind { continue }
		mut args := pi_columns(kind, row, seq)!
		args << encode(row)
		mut statement := 'INSERT INTO ${table.name(prefix)} VALUES (${table.values})'
		if table.update != '' {
			statement += ' ON CONFLICT(id) DO UPDATE SET ${table.update},record=excluded.record'
		}
		changes.rows << PiInsert{statement, args}
		return
	}
	return error(pi_invalid)
}

fn (s &PiSchema) changes(state &JsonlState, d &MemoryDraft) !PiChanges {
	seq := d.part.seq
	mut changes := PiChanges{}
	for id, kind in d.part.claimed {
		if id !in state.claimed {
			changes.rows << PiInsert{'INSERT INTO ${s.prefix}record_ids VALUES (?,?)', [
				id.str(),
				kind,
			]}
		}
	}
	mut revisions := map[i64]map[string]json2.Any{}
	for raw in d.writes {
		op := raw.as_map()
		kind := str_field(op, 'type')
		match kind {
			'document.create' {
				revisions[query_id(query_object(op, 'record')!, 'id')!] = query_object(op, 'content')!
			}
			'document.change' { revisions[query_id(op, 'id')!] = query_object(op, 'content')! }
			'document.retire' {}
			else { changes.add(s.prefix, kind, query_object(op, 'value')!, seq)! }
		}
	}
	for id, life in d.part.lifetimes {
		retire := life.retired == seq
		if life.created == seq || retire { changes.add(s.prefix, 'document', life.record, seq)! }
		content := (revisions[id] or { map[string]json2.Any{} }).clone()
		kind := str_field(content, 'kind')
		base := kind == 'base'
		if contracts.pi_clear_revisions(life.current_only, base, retire) {
			changes.clear << id.str()
		}
		if content.len == 0 || (life.current_only && retire) { continue }
		value := field(content, if base { 'value' } else { 'ops' })
		changes.rows << PiInsert{'INSERT INTO ${s.prefix}document_revisions VALUES (?,?,?,?,?)', [
			id.str(),
			seq.str(),
			kind,
			query_id(content, 'version')!.str(),
			encode(value),
		]}
	}
	return changes
}

fn (s &PiSchema) apply(db &sqlite.Connection, changes &PiChanges) ! {
	if changes.clear.len > 0 {
		stmt := db.prepare('DELETE FROM ${s.prefix}document_revisions WHERE document_id=?')!
		defer { stmt.close() }
		for id in changes.clear { stmt.delete_rows([id])! }
	}
	for row in changes.rows { pi_one(db, row.statement, row.args)! }
}

fn (mut o PiOwner) write(request map[string]json2.Any) !LiveCommit {
	o.gate.lock()
	defer { o.gate.unlock() }
	expected := field(request, 'expectedSequence').i64()
	batches := field(request, 'batches').as_array()
	if o.closed || !o.writer || o.memory.state.seq != expected || batches.len > 64 {
		return error(pi_invalid)
	}
	o.db.exec('BEGIN IMMEDIATE')!
	mut committed := false
	defer {
		if !committed { o.db.exec('ROLLBACK') or { o.stop() } }
	}
	// Recheck the head under SQLite's writer lock, including if another
	// process committed since this handle last refreshed.
	o.schema.check(o.db, false, false)!
	mut memory := o.schema.load(o.db)!
	current := memory.state.seq
	if current != expected { return error(pi_invalid) }
	if memory.next_id < o.memory.next_id { memory.next_id = o.memory.next_id }
	mut copies := JsonlCopyBudget{}
	mut count := 0
	for batch in batches {
		if batch !is []json2.Any { break }
		d := memory.prepare(batch.as_array(), memory.state.seq + 1, mut copies) or { break }
		changes := o.schema.changes(&memory.state, &d) or { break }
		o.schema.apply(o.db, &changes)!
		memory.install(d)!
		count++
	}
	if count == 0 { return LiveCommit{ previous: expected, refused: batches.len > 0 } }
	next := contracts.pi_next_sequence(o.writer, current, expected, count)
	if next == 0 || next != memory.state.seq + 1 { return error(pi_invalid) }
	pi_one(o.db, 'UPDATE ${o.schema.prefix}durable_metadata SET next_id=?,next_seq=? WHERE singleton=1 AND next_seq=?',
		[memory.next_id.str(), next.str(), (expected + 1).str()])!
	// Check that the resulting store can be reopened, within the same
	// resource limits, before it becomes visible to other connections.
	snapshot := o.schema.load(o.db)!
	if snapshot.state.seq != memory.state.seq || snapshot.next_id != memory.next_id {
		return error(pi_corrupt)
	}
	o.db.commit()!
	committed = true
	o.memory = snapshot
	mut result := []i64{cap: count}
	for i in 0 .. count {
		seq := contracts.pi_receipt(committed, expected, count, i)
		if seq == 0 {
			o.stop()
			return error(pi_invalid)
		}
		result << seq
	}
	return LiveCommit{ previous: expected, refused: count != batches.len, receipts: result }
}
