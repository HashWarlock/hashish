module durable

// Pi packages/durable/src/storage/store/{commit,documents,tables}.ts.
// See docs/vroom/PI-LICENSE. Only Durable writes are accepted here. Table
// definitions, indexes, record claims and engine metadata are derived.
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, str_field }
import json2

const store_invalid = 'Invalid Durable Chord operation'

fn store_layout(owner string) ![]json2.Any {
	text := $embed_file('@VMODROOT/hashish/internal/durable/chord_layout.json').to_string()
	mut layout := []json2.Any{}
	for item in parse_json(text)!.as_array() {
		mut row := item.as_map().clone()
		row['table'] = owner + ':' + str_field(row, 'table')
		layout << json2.Any(row)
	}
	return layout
}

fn store_put(table string, row map[string]json2.Any) json2.Any {
	mut columns := map[string]json2.Any{}
	if 'record' in row { columns['record'] = 1 }
	version := if table.all_after(':') in ['tasks', 'submissions'] { 2 } else { 1 }
	return {
		'kind': json2.Any('put')
		'table': table
		'row': row
		'version': version
		'columns': columns
	}
}

fn store_claim(owner string, id i64, kind string) json2.Any {
	return store_put(owner + ':record_ids', {'id': json2.Any(id), 'record_type': kind})
}

fn store_rows(owner string, kind string, value map[string]json2.Any, seq i64) ![]json2.Any {
	cells := pi_columns(kind, value, seq)!
	mut row := {'id': json2.Any(cells[0].i64())}
	if kind == 'conversation' {
		row['owner_conversation_id'] = cells[1].i64()
		row['owner_task_id'] = cells[2].i64()
	} else {
		row['conversation_id'] = cells[1].i64()
	}
	match kind {
		'entry' { row['commit_seq'] = seq }
		'task' {
			row['kind'] = cells[2]
			row['status'] = cells[3]
			row['abort_requested'] = cells[4].int()
			row['background'] = cells[5].int()
		}
		'submission' {
			row['request_id'] = str_field(value, 'requestId')
			row['status'] = cells[3]
		}
		else {}
	}
	row['record'] = value
	table := if kind == 'entry' { 'entries' } else { kind + 's' }
	mut result := [store_put(owner + ':' + table, row)]
	if kind == 'entry' && 'head' in value {
		result << store_put(owner + ':entry_heads', {
			'id': json2.Any(cells[0].i64())
			'conversation_id': cells[1].i64()
		})
	}
	return result
}

fn store_create(owner string, life JsonlLifetime, content map[string]json2.Any) !json2.Any {
	mut meta := life.record.clone()
	meta.delete('retiredAt')
	cells := pi_columns('document', meta, life.created)!
	namespace := if cells[4] == 'session' { 'session' } else { cells[4] + ':' + cells[5] }
	mut record := {
		'id':          field(meta, 'id')
		'owner':       json2.Any(owner)
		'namespace':   namespace
		'kind':        cells[1]
		'history':     if life.current_only { 'latest' } else { 'rewindable' }
		'createdAt':   life.created
		'meta':        encode(meta)
		'revision':    1
		'version':     field(content, 'version')
		'fingerprint': ''
	}
	if 'key' in meta { record['key'] = cells[3] }
	if life.retired > 0 { record['retiredAt'] = life.retired }
	base := {'version': field(content, 'version'), 'fingerprint': json2.Any(''), 'value': field(content, 'value')}
	return {'kind': json2.Any('document.create'), 'record': record, 'base': base}
}

struct StoreProjection {
	owner string
mut:
	memory    &MemoryStorage = new_memory_store()
	revisions map[i64]i64
	// An imported archive retains state at floor. Only later commits exist.
	base      []json2.Any
	floor     i64
	commits   []json2.Any
	next      i64 = 2
	bytes     int
}

fn store_other_address(record map[string]json2.Any) !string {
	if str_field(record, 'key') != '' { return '' }
	mut other := tail_snapshot(record).as_map()
	if 'key' in other { other.delete('key') } else { other['key'] = '' }
	address, _ := jsonl_address(other)!
	return address
}

// Empty and absent keys share an engine address. MemoryStorage indexes
// them separately. Check the other spelling against the post-commit view.
fn store_address(state &JsonlState, d &MemoryDraft, life JsonlLifetime) ! {
	if life.retired != 0 || str_field(life.record, 'key') != '' { return }
	address := store_other_address(life.record)!
	if address in d.part.current || (address !in d.addresses && address in state.current) {
		return error(store_invalid)
	}
}

// Rows precede document changes. Retire old incarnations before creating
// any replacements, preserving first-touch order within each group.
fn (s &StoreProjection) writes(d &MemoryDraft) ![]json2.Any {
	seq := d.part.seq
	mut result := []json2.Any{}
	mut claimed := map[i64]bool{}
	mut edits := map[i64]map[string]json2.Any{}
	for item in d.writes {
		op := item.as_map()
		kind := str_field(op, 'type')
		if !kind.starts_with('document.') {
			value := query_object(op, 'value')!
			id := query_id(value, 'id')!
			if id !in claimed && id !in s.memory.state.claimed {
				result << store_claim(s.owner, id, kind)
				claimed[id] = true
			}
			for row in store_rows(s.owner, kind, value, seq)! { result << row }
			continue
		}
		id := if kind == 'document.create' { query_id(query_object(op, 'record')!, 'id')! } else { query_id(op, 'id')! }
		if kind == 'document.retire' {
			if id !in edits { edits[id] = map[string]json2.Any{} }
			continue
		}
		content := query_object(op, 'content')!
		if str_field(content, 'kind') == 'base' {
			query_keys(content, ['kind', 'version', 'value'])!
		} else {
			query_keys(content, ['kind', 'version', 'ops'])!
		}
		edits[id] = content.clone()
	}
	mut creates := []json2.Any{}
	for id, content in edits {
		life := d.part.lifetimes[id] or { return error(store_invalid) }
		if life.created == seq {
			store_address(s.memory.state, d, life)!
			creates << store_claim(s.owner, id, 'document')
			creates << store_create(s.owner, life, content)!
			continue
		}
		mut revision := s.revisions[id] or { return error(store_invalid) }
		if content.len != 0 {
			mut stored := content.clone()
			if str_field(stored, 'kind') == 'base' { stored['fingerprint'] = '' }
			result << json2.Any({'kind': json2.Any('document.change'), 'id': id,
				'revision': revision, 'content': stored})
			revision++
		}
		if life.retired == seq {
			result << json2.Any({'kind': json2.Any('document.retire'), 'id': id, 'revision': revision})
		}
	}
	for create in creates { result << create }
	return result
}

// Raise before the first batch. A later explicit ID in a series changes
// the watermark of every published commit, even the first.
fn store_watermark(start i64, batches []json2.Any) i64 {
	mut next := start
	for batch in batches {
		if batch !is []json2.Any { break }
		for item in batch.as_array() {
			if item !is map[string]json2.Any { return next }
			kind := str_field(item, 'type')
			if kind in ['document.retire', 'document.change'] { continue }
			key := if kind in ['document.copy', 'document.create'] { 'record' } else { 'value' }
			record := query_object(item, key) or { return next }
			id := query_id(record, 'id') or { return next }
			next = contracts.store_raise(next, id)
		}
	}
	return next
}
