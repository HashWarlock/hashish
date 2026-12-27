module durable

// Pi Durable storage/sqlite/{rows,commit}.ts. See docs/vroom/PI-LICENSE.
// Derive the indexes from each record on both read and write so a stale
// or inconsistent index cannot change a query result.
import hashish.internal.contracts
import hashish.internal.model { field, parse_json, str_field }
import hashish.internal.sqlite
import json2

struct PiTable {
	kind    string
	columns string
	values  string
	update  string
}

const pi_tables = [
	PiTable{'conversation', "id,coalesce(owner_conversation_id,''),coalesce(owner_task_id,'')", "?,nullif(?,''),nullif(?,''),?", ''},
	PiTable{'entry', "id,conversation_id,coalesce(head,''),commit_seq", "?,?,nullif(?,''),?,?", ''},
	PiTable{'task', 'id,conversation_id,kind,status,abort_requested,background', '?,?,?,?,?,?,?', 'conversation_id=excluded.conversation_id,kind=excluded.kind,status=excluded.status,abort_requested=excluded.abort_requested,background=excluded.background'},
	PiTable{'submission', "id,conversation_id,coalesce('+'||request_id,''),status", "?,?,substr(nullif(?,''),2),?,?", 'conversation_id=excluded.conversation_id,request_id=excluded.request_id,status=excluded.status'},
	PiTable{'document', "id,kind,family,key_value,scope_kind,owner_id,created_at,coalesce(retired_at,'')", "?,?,?,?,?,?,?,nullif(?,''),?", 'retired_at=excluded.retired_at'},
]

fn (t PiTable) name(prefix string) string {
	return prefix + if t.kind == 'entry' { 'entries' } else { t.kind + 's' }
}

fn pi_optional(row map[string]json2.Any, key string) !string {
	if key !in row { return '' }
	return query_id(row, key)!.str()
}

fn pi_index_text(row map[string]json2.Any, key string) !string {
	if field(row, key) !is string { return error(pi_corrupt) }
	text := str_field(row, key)
	if text.contains('\x00') { return error(pi_corrupt) }
	return text
}

fn pi_flag(row map[string]json2.Any, key string) !string {
	if key !in row { return '0' }
	value := field(row, key)
	if value !is bool { return error(pi_corrupt) }
	return if value { '1' } else { '0' }
}

fn pi_columns(kind string, row map[string]json2.Any, seq i64) ![]string {
	id := query_id(row, 'id')!.str()
	if kind == 'conversation' {
		owner := if 'owner' in row { query_object(row, 'owner')! } else { map[string]json2.Any{} }
		return [id, pi_optional(owner, 'conversationId')!, pi_optional(owner, 'taskId')!]
	}
	if kind == 'document' {
		scope := jsonl_scope(field(row, 'scope'))!
		key := if 'key' in row { pi_index_text(row, 'key')! } else { '' }
		return [id, pi_index_text(row, 'kind')!, if 'key' in row { '1' } else { '0' }, key, scope.kind,
			scope.owner.str(), query_id(row, 'createdAt')!.str(), pi_optional(row, 'retiredAt')!]
	}
	conversation := query_id(row, 'conversationId')!.str()
	match kind {
		'entry' { return [id, conversation, pi_optional(row, 'head')!, seq.str()] }
		'task' {
			state := query_object(row, 'state')!
			return [id, conversation, pi_index_text(row, 'kind')!, str_field(state, 'status'),
				pi_flag(row, 'abortRequested')!, pi_flag(row, 'background')!]
		}
		'submission' {
			// Prefix non-NULL values so the empty request ID stays distinct.
			request := if 'requestId' in row { '+' + pi_index_text(row, 'requestId')! } else { '' }
			return [id, conversation, request, str_field(row, 'status')]
		}
		else { return error(pi_corrupt) }
	}
}

struct PiDoc {
	created i64
	retired i64
	latest  bool
mut:
	previous i64
}

struct PiEvent {
	id     i64
	action JsonlDocAction
}

struct PiProjection {
	head i64
mut:
	last_seen i64
	state     JsonlState
	docs      map[i64]PiDoc
	events    map[i64][]PiEvent
	rows      int = recovery_max_records
	bytes     i64 = recovery_max_bytes
}

fn (mut p PiProjection) read(db &sqlite.Connection, statement string) ![][]string {
	rows := db.query_limited(statement, [], p.rows, p.bytes)!
	p.rows -= rows.len
	for row in rows {
		for cell in row { p.bytes -= cell.len }
	}
	return rows
}

fn (mut p PiProjection) decode(text string) !json2.Any {
	members := jsonl_members(text, false)!
	value := parse_json(text)!
	mut budget := JsonlBudget{}
	if !budget.accepts(value, 0) || budget.members != members || !p.state.budget.accepts(value, 0) {
		return error(pi_corrupt)
	}
	return value
}

fn (mut p PiProjection) record(kind string, cells []string) ! {
	raw := p.decode(cells.last())!
	if raw !is map[string]json2.Any { return error(pi_corrupt) }
	check_commit_numbers(cells.last(), 0)!
	row := raw.as_map()
	seq := if kind == 'entry' { pi_number(cells[3])! } else { i64(0) }
	if (kind == 'entry' && (seq <= 0 || seq > p.head))
		|| cells[..cells.len - 1] != pi_columns(kind, row, seq)! {
		return error(pi_corrupt)
	}
	if seq > p.last_seen { p.last_seen = seq }
	if kind != 'document' {
		p.state.lookup.remember(kind, row, seq, p.state.submissions)
		p.state.store_record(kind, row)!
		return
	}
	id := p.state.claim(row, 'document')!
	created := query_id(row, 'createdAt')!
	retired := query_optional_id(row, 'retiredAt', 0)!
	if created < 1 || created > p.head || ('retiredAt' in row && (retired < created || retired > p.head)) {
		return error(pi_corrupt)
	}
	mut clean := row.clone()
	clean.delete('createdAt')
	clean.delete('retiredAt')
	jsonl_create_record(clean)!
	scope := jsonl_scope(field(clean, 'scope'))!
	p.docs[id] = PiDoc{
		created: created
		retired: retired
		latest:  scope.kind != 'conversation' || str_field(clean, 'history') == 'latest'
	}
	p.events[created] << PiEvent{id, JsonlDocAction{ create: clean }}
	if retired != 0 { p.events[retired] << PiEvent{id, JsonlDocAction{ retire: true }} }
}

fn (mut p PiProjection) revision(cells []string) ! {
	id := pi_number(cells[0])!
	seq := pi_number(cells[1])!
	mut doc := p.docs[id] or { return error(pi_corrupt) }
	base := cells[2] == 'base'
	if !contracts.pi_revision(doc.created, doc.retired, doc.previous, seq, p.head, doc.latest, base) {
		return error(pi_corrupt)
	}
	mut content := {
		'kind':    json2.Any(cells[2])
		'version': pi_number(cells[3])!
	}
	content[if base { 'value' } else { 'ops' }] = p.decode(cells[4])!
	if !jsonl_content(content) { return error(pi_corrupt) }
	p.events[seq] << PiEvent{id, JsonlDocAction{ content: content }}
	doc.previous = seq
	p.docs[id] = doc
}

// Build a coherent projection in the transaction that checked the schema.
// Reconstruct by sequence. An address can move between IDs in one commit.
fn (s &PiSchema) load(db &sqlite.Connection) !&MemoryStorage {
	meta := db.query_limited('SELECT singleton,next_id,next_seq FROM ${s.prefix}durable_metadata', [], 1, 48)!
	if meta.len != 1 || meta[0][0] != '1' { return error(pi_corrupt) }
	next_id := pi_number(meta[0][1])!
	next_seq := pi_number(meta[0][2])!
	if !contracts.pi_metadata(next_id, 1, next_seq, 0) { return error(pi_corrupt) }
	mut p := PiProjection{ head: next_seq - 1 }
	for table in pi_tables {
		// SQLite's request index breaks ties by ascending rowid. The
		// in-memory projection retains the last value it sees.
		order := if table.kind == 'submission' { 'DESC' } else { 'ASC' }
		for row in p.read(db, 'SELECT ${table.columns},record FROM ${table.name(s.prefix)} ORDER BY id ${order}')! {
			p.record(table.kind, row)!
		}
	}
	ids := db.query_limited('SELECT id,record_type FROM ${s.prefix}record_ids', [], p.state.claimed.len, 2_097_152)!
	if ids.len != p.state.claimed.len { return error(pi_corrupt) }
	for row in ids {
		id := pi_number(row[0])!
		if id !in p.state.claimed || p.state.claimed[id] != row[1] { return error(pi_corrupt) }
	}
	for row in p.read(db, 'SELECT document_id,seq,kind,version,content FROM ${s.prefix}document_revisions ORDER BY document_id,seq')! {
		p.revision(row)!
	}
	p.materialize(false)!
	mut memory := memory_from_store(JsonlRecovery{ state: p.state })
	if !contracts.pi_metadata(next_id, memory.next_id - 1, next_seq, p.last_seen) {
		return error(pi_corrupt)
	}
	memory.next_id = next_id
	return memory
}

// Both SQLite snapshots and Chord archives replay at the original sequence.
fn (mut p PiProjection) materialize(singletons bool) ! {
	for _, doc in p.docs {
		if doc.previous == 0 && !(doc.latest && doc.retired != 0) { return error(pi_corrupt) }
	}
	for seq in p.events.keys().sorted() {
		if seq > p.last_seen { p.last_seen = seq }
		mut actions := map[i64]JsonlDocAction{}
		for event in p.events[seq] {
			mut action := actions[event.id] or { JsonlDocAction{} }
			if event.action.create.len > 0 { action.create = event.action.create.clone() }
			if event.action.content.len > 0 { action.content = event.action.content.clone() }
			if event.action.retire { action.retire = true }
			actions[event.id] = action
		}
		p.state.apply_actions(actions, seq)!
		if singletons {
			// Chord maps a missing and an empty key to the same address.
			for _, action in actions {
				if action.create.len == 0 || action.retire { continue }
				other := store_other_address(action.create)!
				if other != '' && other in p.state.current { return error(pi_corrupt) }
			}
		}
	}
	if p.state.lifetimes.len != p.docs.len { return error(pi_corrupt) }
	p.state.seq = p.head
}
