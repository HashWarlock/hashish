module durable

// Pi packages/chord/src/store/export.ts. See docs/vroom/PI-LICENSE.
// Fold the validated outbox on demand. Archive rows are current by key,
// while the outbox itself keeps every overwrite and retired payload.
import hashish.internal.contracts
import hashish.internal.model { field, sorted_keys, str_field }
import json2

struct StoreArchive {
mut:
	tables    map[string]json2.Any
	indexes   map[string][]json2.Any
	rows      map[string]map[i64]json2.Any
	records   map[i64]map[string]json2.Any
	revisions map[i64][]json2.Any
}

fn (mut a StoreArchive) document(op map[string]json2.Any, kind string, seq i64) ! {
	creating := kind == 'document.create'
	retiring := kind == 'document.retire'
	id := if creating { query_id(query_object(op, 'record')!, 'id')! } else { query_id(op, 'id')! }
	mut record := if creating { query_object(op, 'record')!.clone() } else { a.records[id]!.clone() }
	if creating && str_field(record, 'key') == '' { record.delete('key') }
	if retiring { record['retiredAt'] = seq }
	mut content := map[string]json2.Any{}
	if !retiring {
		content = query_object(op, if creating { 'base' } else { 'content' })!.clone()
		if creating {
			content['kind'] = 'base'
		} else {
			record['revision'] = query_id(op, 'revision')! + 1
			record['version'] = field(content, 'version')
		}
		content.delete('fingerprint')
	}
	a.records[id] = record.clone()
	latest := str_field(record, 'history') == 'latest'
	retired := 'retiredAt' in record
	if contracts.pi_clear_revisions(latest, str_field(content, 'kind') == 'base', retired) {
		a.revisions.delete(id)
	}
	if !retiring && !(retired && latest) {
		a.revisions[id] << json2.Any({'kind': json2.Any('document.revision'),
			'id': id, 'seq': seq, 'content': content})
	}
}

fn (mut a StoreArchive) add(commit map[string]json2.Any) ! {
	seq := query_id(commit, 'seq')!
	for item in field(commit, 'writes').as_array() {
		op := item.as_map()
		kind := str_field(op, 'kind')
		match kind {
			'table', 'index', 'put' { a.retain(item)! }
			else { a.document(op, kind, seq)! }
		}
	}
}

fn (s &StoreProjection) archive() !json2.Any {
	mut a := StoreArchive{}
	// Start from the validated snapshot, then fold only the new outbox.
	for item in s.base { a.retain(item)! }
	for commit in s.commits { a.add(commit.as_map())! }
	return a.parts(s.memory.state.seq, s.next)!
}

fn (mut a StoreArchive) retain(item json2.Any) ! {
	op := item.as_map()
	table := str_field(op, 'table')
	match str_field(op, 'kind') {
		'manifest', 'end' {}
		'table' { a.tables[table] = item }
		'index' { a.indexes[table] << item }
		'put' { a.rows[table][query_id(query_object(op, 'row')!, 'id')!] = item }
		'document.create' {
			record := query_object(op, 'record')!
			a.records[query_id(record, 'id')!] = record.clone()
		}
		'document.revision' { a.revisions[query_id(op, 'id')!] << item }
		else { return error(store_invalid) }
	}
}

fn (a &StoreArchive) parts(head i64, next i64) !json2.Any {
	mut parts := [json2.Any({'kind': json2.Any('manifest'), 'format': 1, 'schema': 4,
		'lastSeq': head, 'nextId': next})]
	for name in sorted_keys(a.tables.keys()) {
		parts << a.tables[name]!
		if rows := a.rows[name] { for row in jsonl_ordered(rows) { parts << row } }
		if indexes := a.indexes[name] { for index in indexes { parts << index } }
	}
	mut ids := a.records.keys()
	ids.sort()
	for id in ids {
		parts << json2.Any({'kind': json2.Any('document.create'), 'record': a.records[id]!})
		if revisions := a.revisions[id] { for revision in revisions { parts << revision } }
	}
	parts << json2.Any({'kind': json2.Any('end'), 'writes': parts.len - 1})
	return tail_snapshot(parts)
}
