module durable

// Pi packages/chord/src/store/{export,import}.ts and Durable StoreStorage.
// See docs/vroom/PI-LICENSE. Only the private, single-owner layout can be
// restored. Rebuild all derived data before one conditional publication.
import hashish.internal.contracts
import hashish.internal.model { encode, field, parse_json, str_field }
import json2

pub const archive_bytes = 1_048_576

pub fn decode_chord_archive(line string) ![]json2.Any {
	if line.len > archive_bytes { return error(store_invalid) }
	members := jsonl_members(line, false)!
	raw := parse_json(line)!
	mut budget := JsonlBudget{bytes: archive_bytes}
	if raw !is map[string]json2.Any { return error(store_invalid) }
	frame := raw.as_map()
	if frame.len != 1 || !budget.accepts(frame, 0) || budget.members != members { return error(store_invalid) }
	parts := field(frame, 'result')
	if parts !is []json2.Any { return error(store_invalid) }
	check_record_numbers(line, 3, true)!
	return parts
}

pub fn import_chord_archive(root string, name string, owner string, parts []json2.Any) !ChordStore {
	mut o := new_store_owner(root, name, 'create', owner)!
	mut budget := JsonlBudget{bytes: archive_bytes}
	if !budget.accepts(parts, 0) { return error(store_invalid) }
	loaded, revision, replica := o.load()!
	if !contracts.archive_target(replica, revision, loaded.memory.state.seq == 0, o.writable) {
		return error(store_invalid)
	}
	o.projection = store_from_archive(owner, tail_snapshot(parts).as_array())!
	o.publish_batch({'owner': json2.Any(owner), 'replica': false, 'archive': o.projection.base})!
	return ChordStore{owner: o}
}

fn (mut p PiProjection) archive_record(kind string, value map[string]json2.Any, seq i64) !i64 {
	id := query_id(value, 'id')!
	if id in p.state.claimed { return error(store_invalid) }
	mut cells := pi_columns(kind, value, seq)!
	cells << encode(value)
	p.record(kind, cells)!
	return id
}

fn (mut p PiProjection) archive_row(owner string, op map[string]json2.Any, mut expected StoreArchive) ! {
	name := str_field(op, 'table')
	if !name.starts_with(owner + ':') { return error(store_invalid) }
	table := name.all_after(':')
	if table in ['record_ids', 'entry_heads'] { return }
	if table !in ['entries', 'tasks', 'conversations', 'submissions'] { return error(store_invalid) }
	row := query_object(op, 'row')!
	kind := if table == 'entries' { 'entry' } else { table[..table.len - 1] }
	value := query_object(row, 'record')!
	seq := if kind == 'entry' { query_id(row, 'commit_seq')! } else { i64(0) }
	if kind == 'entry' && seq < 2 { return error(store_invalid) }
	id := p.archive_record(kind, value, seq)!
	expected.retain(store_claim(owner, id, kind))!
	for write in store_rows(owner, kind, value, seq)! { expected.retain(write)! }
}

fn (mut p PiProjection) archive_document(owner string, op map[string]json2.Any, mut expected StoreArchive) ! {
	record := query_object(op, 'record')!
	meta := str_field(record, 'meta')
	mut value, _, _ := parse_memory_frame(meta)!
	check_commit_numbers(meta, 0)!
	if 'retiredAt' in value || !jsonl_integer(record, 'version', 1) { return error(store_invalid) }
	if 'retiredAt' in record { value['retiredAt'] = field(record, 'retiredAt') }
	id := p.archive_record('document', value, 0)!
	doc := p.docs[id]!
	life := JsonlLifetime{created: doc.created, retired: doc.retired, current_only: doc.latest, record: value}
	create := store_create(owner, life, {'version': field(record, 'version')})!
	mut rebuilt := query_object(create.as_map(), 'record')!.clone()
	if str_field(rebuilt, 'key') == '' { rebuilt.delete('key') }
	// Preserve the source's serialization of the independently parsed metadata.
	rebuilt['meta'] = meta
	rebuilt['revision'] = query_id(record, 'revision')!
	expected.records[id] = rebuilt.clone()
	expected.retain(store_claim(owner, id, 'document'))!
}

fn (mut p PiProjection) archive_revision(op map[string]json2.Any) ! {
	query_keys(op, ['kind', 'id', 'seq', 'content'])!
	content := query_object(op, 'content')!
	if !jsonl_content(content) { return error(store_invalid) }
	kind := str_field(content, 'kind')
	key := if kind == 'base' { 'value' } else { 'ops' }
	query_keys(content, ['kind', 'version', key])!
	p.revision([query_id(op, 'id')!.str(), query_id(op, 'seq')!.str(), kind,
		query_id(content, 'version')!.str(), encode(field(content, key))])!
}

fn store_from_archive(owner string, parts []json2.Any) !&StoreProjection {
	if parts.len < 2 || parts[0] !is map[string]json2.Any || parts.last() !is map[string]json2.Any {
		return error(store_invalid)
	}
	manifest := parts[0].as_map()
	head := query_id(manifest, 'lastSeq')!
	next := query_id(manifest, 'nextId')!
	if !contracts.archive_manifest(query_id(manifest, 'format')!, query_id(manifest, 'schema')!,
		head, next, parts.len, query_id(parts.last().as_map(), 'writes')!) { return error(store_invalid) }
	size := encode(parts).len
	if size > archive_bytes { return error(store_invalid) }
	mut expected := StoreArchive{}
	for item in store_layout(owner)! { expected.retain(item)! }
	mut p := PiProjection{head: head}
	for item in parts[1..parts.len - 1] {
		if item !is map[string]json2.Any { return error(store_invalid) }
		op := item.as_map()
		match str_field(op, 'kind') {
			'table', 'index' {} // Compared against the pinned layout below.
			'put' { p.archive_row(owner, op, mut expected)! }
			'document.create' { p.archive_document(owner, op, mut expected)! }
			'document.revision' {
				p.archive_revision(op)!
				expected.retain(item)!
			}
			else { return error(store_invalid) }
		}
	}
	mut minimum := i64(2)
	for id, _ in p.state.claimed { minimum = contracts.store_raise(minimum, id) }
	if next < minimum || (head == 1 && p.state.claimed.len > 0) { return error(store_invalid) }
	mut revisions := map[i64]i64{}
	for id, doc in p.docs {
		record := expected.records[id]!.clone()
		revision := query_id(record, 'revision')!
		kept := expected.revisions[id] or { []json2.Any{} }
		matches := kept.len > 0 && query_id(query_object(kept.last().as_map(), 'content')!, 'version')! == query_id(record, 'version')!
		elapsed := if kept.len > 0 { query_id(kept[0].as_map(), 'seq')! - doc.created } else { i64(0) }
		if !contracts.archive_history(doc.created, doc.retired, head, revision)
			|| !contracts.archive_retention(doc.latest, doc.retired != 0, revision, kept.len,
			elapsed, matches) { return error(store_invalid) }
		revisions[id] = revision
	}
	// Validate the complete ordered stream, including table declarations,
	// record claims, head indexes, exact row projections and the trailer.
	store_same(expected.parts(head, next)!, parts)!
	p.materialize(true)!
	mut memory := memory_from_store(JsonlRecovery{state: p.state})
	memory.next_id = next
	return &StoreProjection{owner: owner, base: parts, floor: head, memory: memory,
		next: next, revisions: revisions, bytes: size}
}
