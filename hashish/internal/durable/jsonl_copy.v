module durable

// Pi packages/durable/src/storage/memory.ts resolveDocumentCopies and
// src/types.ts DocumentCreate. See docs/vroom/PI-LICENSE.
import hashish.internal.model { encode, field, str_field }
import json2

const jsonl_bad_copy = 'Durable document copy rejected'
const jsonl_copy_limit = 64

// The planner shares this budget across all batches in a request.
struct JsonlCopyBudget {
mut:
	copies  int = jsonl_copy_limit
	bytes   int = recovery_max_bytes
	values  int = recovery_max_values
	history JsonlEditBudget
}

fn jsonl_create_record(record map[string]json2.Any) ! {
	query_keys(record, ['id', 'kind', 'key', 'scope', 'history', 'fork'])!
	query_id(record, 'id')!
	query_document_scope(record)!
	if field(record, 'kind') !is string || ('key' in record && field(record, 'key') !is string) {
		return error(jsonl_bad_state)
	}
	if str_field(field(record, 'scope').as_map(), 'kind') != 'conversation' {
		if 'history' in record || 'fork' in record { return error(jsonl_bad_state) }
		return
	}
	history := str_field(record, 'history')
	mode := str_field(record, 'fork')
	if history !in ['latest', 'rewindable'] || (mode !in ['current', 'initial']
		&& !(history == 'rewindable' && mode == 'asOf')) {
		return error(jsonl_bad_state)
	}
}

fn (s &JsonlState) resolve_copy(write map[string]json2.Any, changed map[i64]bool, mut budget JsonlCopyBudget) !json2.Any {
	query_keys(write, ['type', 'record', 'source'])!
	record := query_object(write, 'record')!
	jsonl_create_record(record)!
	if str_field(field(record, 'scope').as_map(), 'kind') != 'conversation' {
		return error(jsonl_bad_copy)
	}
	source := query_object(write, 'source')!
	query_keys(source, ['id', 'at'])!
	id := query_id(source, 'id')!
	at := query_at(source)!
	if id in changed { return error(jsonl_bad_copy) }
	stored := s.read_document_with_budget(id, at, mut budget.history)!
	if stored !is map[string]json2.Any { return error(jsonl_bad_copy) }
	previous := query_object(stored, 'record')!
	scope := query_object(previous, 'scope')!
	if str_field(scope, 'kind') != 'conversation' || !jsonl_integer(scope, 'conversationId', -jsonl_safe_max) {
		return error(jsonl_bad_copy)
	}
	for name in ['kind', 'key', 'history', 'fork'] {
		if field(previous, name) != field(record, name) { return error(jsonl_bad_copy) }
	}
	resolved := json2.Any({
		'type':    json2.Any('document.create')
		'record':  tail_snapshot(record)
		'content': json2.Any({
			'kind':    json2.Any('base')
			'version': field(stored, 'version')
			'value':   field(stored, 'value')
		})
	})
	// Charge both the tree and the complete encoding, including escapes.
	mut tree := JsonlBudget{ values: budget.values, bytes: budget.bytes }
	if !tree.accepts(resolved, 0) { return error(jsonl_bad_copy) }
	size := encode(resolved).len
	if size > budget.bytes { return error(jsonl_bad_copy) }
	budget.values = tree.values
	budget.bytes -= size
	return resolved
}

fn (s &JsonlState) resolve_copies(writes []json2.Any, mut budget JsonlCopyBudget) ![]json2.Any {
	mut copies := []int{}
	for i, raw in writes {
		if raw is map[string]json2.Any && str_field(raw, 'type') == 'document.copy' {
			if copies.len >= budget.copies { return error(jsonl_bad_copy) }
			copies << i
		}
	}
	if copies.len == 0 { return writes }
	budget.copies -= copies.len
	// Detect conflicts regardless of write order, including copy chains.
	// Ordinary writes are checked by the planner after resolution.
	mut changed := map[i64]bool{}
	for raw in writes {
		if raw !is map[string]json2.Any { continue }
		op := raw.as_map()
		match str_field(op, 'type') {
			'document.create', 'document.copy' {
				target := field(op, 'record')
				if jsonl_identity(target) { changed[field(target.as_map(), 'id').i64()] = true }
			}
			'document.change', 'document.retire' {
				if jsonl_identity(raw) { changed[field(op, 'id').i64()] = true }
			}
			else {}
		}
	}
	mut out := writes.clone()
	for i in copies {
		out[i] = s.resolve_copy(writes[i].as_map(), changed, mut budget) or {
			return error(jsonl_bad_copy)
		}
	}
	return out
}
